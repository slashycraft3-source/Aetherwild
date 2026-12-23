class_name WaterSim
extends RefCounted
## Physically based surface-water model on a local heightfield grid around the player.
##
## SURFACE FLOW: shallow-water equations in the "local inertial" form of de Almeida et al. (2012), as used by
## LISFLOOD-FP. Each cell-face carries a flux q (m^2/s):
##   q' = ( q - g * h_f * dt * d(eta)/dx ) / ( 1 + g * dt * n^2 * |q| / h_f^(7/3) )
## eta = bed + depth (free surface), h_f = flow depth at the face, n = Manning roughness. Mass is conserved by
## construction (every flux adds to one cell what it removes from its neighbour); lake-at-rest is preserved.
## INFILTRATION: Green-Ampt per cell, f = Ks * (1 + psi*dtheta / F), F = cumulative infiltrated depth; the
## capacity recovers slowly when the surface is dry (assumed 6 h time constant - NOT from a table).
## SOURCES: rain (m/s), springs (constant discharge), evaporation (m/s); sea cells absorb water; open window
## edges are free outfalls at Manning normal depth.
## CLOCK: rain, infiltration, evaporation and capacity recovery run on a compressed clock (`clock` x real time) so
## weather on a game time scale (minutes) has a visible hydrological effect. Flow itself is always real time.
## clock = 1 is real time. The ratio rain : infiltration : evaporation is physical either way.
##
## VALIDATED against analytic solutions in tests/water_test.gd (Manning plane equilibrium, Green-Ampt cumulative
## infiltration, lake at rest, mass ledger). NOT calibrated against any real catchment.
## LIMITS: 3 m cells (streams narrower than that are not resolved); local window only (water leaving it is gone);
## no erosion/sediment, no groundwater flow, no snow/ice; parameters are textbook values by surface class, not
## measured for this terrain; no convective-acceleration term (fine for Froude < 1, wrong for hydraulic jumps).

const G := 9.81
const WATER_LEVEL := 2.0

# Surface classes: Manning n (TR-55 sheet-flow table), Green-Ampt Ks (m/s) and psi*dtheta (m)
# (Rawls, Brakensiek & Miller 1983 typical values - quoted from memory, not re-checked).
# Rock Ks is an order-of-magnitude assumption.
const CLASS_GRASS := {"n": 0.15, "ks": 3.67e-6, "ga": 0.0267}     # short grass on loam (1.32 cm/h)
const CLASS_FOREST := {"n": 0.40, "ks": 3.67e-6, "ga": 0.0267}    # woods, light underbrush
const CLASS_SAND := {"n": 0.03, "ks": 3.27e-5, "ga": 0.0173}      # sand (11.8 cm/h)
const CLASS_CLAY := {"n": 0.05, "ks": 1.7e-7, "ga": 0.0633}       # clay (0.06 cm/h)
const CLASS_ROCK := {"n": 0.035, "ks": 1.0e-8, "ga": 0.01}
const SPRING_DISCHARGE := 2.0e-3   # m^3/s (2 L/s) per spring cell

var n: int
var cell: float
var area: float
var origin := Vector2(1e9, 1e9)    # world XZ of the corner of cell (0,0)
var terrain: TerrainGen

var z: PackedFloat64Array          # bed height
var d: PackedFloat64Array          # water depth (m)
var qx: PackedFloat64Array         # flux across face between (i,j) and (i+1,j), stored at (i,j)
var qz: PackedFloat64Array         # flux across face between (i,j) and (i,j+1), stored at (i,j)
var dd: PackedFloat64Array         # scratch: depth change
var man: PackedFloat64Array        # Manning n
var ks: PackedFloat64Array         # Green-Ampt saturated conductivity (m/s); 0 = impermeable
var ga: PackedFloat64Array         # Green-Ampt psi * dtheta (m)
var gF: PackedFloat64Array         # cumulative infiltration F (m)
var soil: PackedFloat64Array       # 0..1 display value derived from F
var spring: PackedFloat64Array     # constant inflow (m/s of depth) per cell
var sink: PackedByteArray          # 1 = lake/sea cell (absorbs water)

# options
var closed := false                # true: no sinks, no open edges (conservation tests)
var clock := 1.0                   # vertical-process clock compression (see header)
var edge_min_slope := 0.002        # minimum slope used for the open-edge outfall (0 = flat edges are walls)
var recovery_tau := 21600.0        # s, infiltration capacity recovery (assumed)

# ledger, in m^3
var m_rain := 0.0
var m_spring := 0.0
var m_infil := 0.0
var m_evap := 0.0
var m_sink := 0.0
var m_edge := 0.0
var m_shift := 0.0                 # water dropped when the window re-centres
var limiter_hits := 0              # times the positivity / CFL safety limiter reduced a flux (0 = pure scheme)

var image_bytes := PackedByteArray()

func _init(p_terrain: TerrainGen, p_n: int = 64, p_cell: float = 3.0) -> void:
	terrain = p_terrain
	n = p_n
	cell = p_cell
	area = cell * cell
	var c := n * n
	for arr_name in ["z", "d", "qx", "qz", "dd", "man", "ks", "ga", "gF", "soil", "spring"]:
		var a := PackedFloat64Array()
		a.resize(c)
		set(arr_name, a)
	sink = PackedByteArray()
	sink.resize(c)
	for k in range(c):
		man[k] = 0.15
		gF[k] = 1.0e-4
	image_bytes.resize(c * 4)

func extent() -> float:
	return n * cell

func total_volume() -> float:
	var s := 0.0
	for i in range(n * n):
		s += d[i]
	return s * area

func ledger_error() -> float:
	## inputs - outputs - stored (should stay ~0 up to float rounding)
	return (m_rain + m_spring) - (m_infil + m_evap + m_sink + m_edge + m_shift) - total_volume()

func _classify(h: float, slope: float, moist: float, forest: float) -> Dictionary:
	if slope > 0.35:
		return CLASS_ROCK
	if h < WATER_LEVEL + 2.0:
		return CLASS_SAND
	if moist > 0.78 and h < WATER_LEVEL + 6.0:
		return CLASS_CLAY
	if forest > 0.25:
		return CLASS_FOREST
	return CLASS_GRASS

## Compute terrain-derived arrays for the window whose corner is the cell-snapped origin nearest `center_xz`.
## Existing water / soil state is carried over where the old and new windows overlap.
func recenter(center_xz: Vector2) -> void:
	var new_origin := Vector2(floorf(center_xz.x / cell - n * 0.5), floorf(center_xz.y / cell - n * 0.5)) * cell
	if new_origin == origin:
		return
	var old_d := d.duplicate()
	var old_F := gF.duplicate()
	var old_qx := qx.duplicate()
	var old_qz := qz.duplicate()
	var old_origin := origin
	var shift_i := int(roundf((new_origin.x - old_origin.x) / cell)) if old_origin.x < 1e8 else 100000
	var shift_j := int(roundf((new_origin.y - old_origin.y) / cell)) if old_origin.x < 1e8 else 100000
	origin = new_origin
	var kept := 0.0
	for j in range(n):
		for i in range(n):
			var k := j * n + i
			var wx := origin.x + (i + 0.5) * cell
			var wz := origin.y + (j + 0.5) * cell
			var h := terrain.height_at(wx, wz)
			z[k] = h
			sink[k] = 0 if closed else (1 if h < WATER_LEVEL else 0)
			var slope := 1.0 - (terrain.normal_at(wx, wz)).y
			var cls := _classify(h, slope, terrain.moisture_at(wx, wz, h), terrain.forest_at(wx, wz))
			man[k] = cls["n"]
			ks[k] = cls["ks"]
			ga[k] = cls["ga"]
			# deterministic springs: wet, elevated, gentle ground
			var hsh := fposmod(sin(floorf(wx / cell) * 12.9898 + floorf(wz / cell) * 78.233) * 43758.5453, 1.0)
			var moist := terrain.moisture_at(wx, wz, h)
			spring[k] = (SPRING_DISCHARGE / area) if (h > 14.0 and moist > 0.5 and slope < 0.3 and hsh < 0.012 and not closed) else 0.0
			var oi := i + shift_i
			var oj := j + shift_j
			if oi >= 0 and oi < n and oj >= 0 and oj < n:
				var ok := oj * n + oi
				d[k] = old_d[ok]
				gF[k] = old_F[ok]
				qx[k] = old_qx[ok]
				qz[k] = old_qz[ok]
				kept += d[k]
			else:
				d[k] = 0.0
				gF[k] = 1.0e-4
				qx[k] = 0.0
				qz[k] = 0.0
			soil[k] = gF[k] / (gF[k] + 0.03)
	if old_origin.x < 1e8:
		var before := 0.0
		for v in old_d:
			before += v
		m_shift += (before - kept) * area

## Advance by dt (s). rain_rate and evap_rate are real rates in m/s (rain 10 mm/h = 2.78e-6 m/s).
func step(dt: float, rain_rate: float, evap_rate: float) -> void:
	var nn := n
	var cl := cell
	var a := area
	var dtv := dt * clock                 # vertical-process time step
	# 1. rain, springs, infiltration, evaporation
	for k in range(nn * nn):
		if sink[k] == 1:
			m_sink += d[k] * a
			d[k] = 0.0
			dd[k] = 0.0
			continue
		var dk := d[k]
		dk += rain_rate * dtv + spring[k] * dt
		m_rain += rain_rate * dtv * a
		m_spring += spring[k] * dt * a
		if ks[k] > 0.0:
			var f_cum := gF[k]
			if dk > 1.0e-9:
				# Green-Ampt solved implicitly over the step (exact for any step size):
				#   (F1-F0) - A*ln((A+F1)/(A+F0)) = Ks*dtv     (Newton, g is convex and increasing)
				var aa := ga[k]
				var kdt := ks[k] * dtv
				var f1 := f_cum + kdt + sqrt(2.0 * aa * kdt)
				for it in range(6):
					var g := (f1 - f_cum) - aa * log((aa + f1) / (aa + f_cum)) - kdt
					f1 = maxf(f1 - g * (aa + f1) / f1, f_cum)
					if absf(g) < 1.0e-7:       # converged to 0.1 micrometre
						break
				var inf := minf(dk, f1 - f_cum)    # limited by the water that is actually there
				dk -= inf
				m_infil += inf * a
				f_cum += inf
			if dk < 1.0e-4:
				f_cum = maxf(f_cum * exp(-dtv / recovery_tau), 1.0e-4)   # capacity recovers when not ponded
			gF[k] = f_cum
			soil[k] = f_cum / (f_cum + 0.03)
		var ev := minf(dk, evap_rate * dtv)
		dk -= ev
		m_evap += ev * a
		d[k] = dk
		dd[k] = 0.0
	# 2. fluxes on x faces
	for j in range(nn):
		var row := j * nn
		for i in range(nn - 1):
			var ka := row + i
			var kb := ka + 1
			if d[ka] <= 1.0e-5 and d[kb] <= 1.0e-5:
				qx[ka] = 0.0
				continue
			var ha := z[ka] + d[ka]
			var hb := z[kb] + d[kb]
			var hf := maxf(ha, hb) - maxf(z[ka], z[kb])
			var q := 0.0
			if hf > 1.0e-5 and sink[ka] == 0 and sink[kb] == 0:
				var nf := 0.5 * (man[ka] + man[kb])
				var qo := qx[ka]
				q = (qo + dt * G * hf * (ha - hb) / cl) / (1.0 + G * dt * nf * nf * absf(qo) / (hf * hf * pow(hf, 0.333333)))
				var lim := hf * cl * 0.4 / dt            # CFL-type cap
				if q > 0.0:
					var ql := minf(lim, d[ka] * cl * 0.25 / dt)   # positivity: a cell has 4 faces
					if q > ql:
						q = ql
						limiter_hits += 1
				elif q < 0.0:
					var ql2 := minf(lim, d[kb] * cl * 0.25 / dt)
					if -q > ql2:
						q = -ql2
						limiter_hits += 1
			qx[ka] = q
			var dv := q * dt / cl
			dd[ka] -= dv
			dd[kb] += dv
	# 3. fluxes on z faces
	for j in range(nn - 1):
		var row2 := j * nn
		for i in range(nn):
			var ka2 := row2 + i
			var kb2 := ka2 + nn
			if d[ka2] <= 1.0e-5 and d[kb2] <= 1.0e-5:
				qz[ka2] = 0.0
				continue
			var ha2 := z[ka2] + d[ka2]
			var hb2 := z[kb2] + d[kb2]
			var hf2 := maxf(ha2, hb2) - maxf(z[ka2], z[kb2])
			var q2 := 0.0
			if hf2 > 1.0e-5 and sink[ka2] == 0 and sink[kb2] == 0:
				var nf2 := 0.5 * (man[ka2] + man[kb2])
				var qo2 := qz[ka2]
				q2 = (qo2 + dt * G * hf2 * (ha2 - hb2) / cl) / (1.0 + G * dt * nf2 * nf2 * absf(qo2) / (hf2 * hf2 * pow(hf2, 0.333333)))
				var lim2 := hf2 * cl * 0.4 / dt
				if q2 > 0.0:
					var ql3 := minf(lim2, d[ka2] * cl * 0.25 / dt)
					if q2 > ql3:
						q2 = ql3
						limiter_hits += 1
				elif q2 < 0.0:
					var ql4 := minf(lim2, d[kb2] * cl * 0.25 / dt)
					if -q2 > ql4:
						q2 = -ql4
						limiter_hits += 1
			qz[ka2] = q2
			var dv2 := q2 * dt / cl
			dd[ka2] -= dv2
			dd[kb2] += dv2
	# 4. apply
	for k in range(nn * nn):
		d[k] = maxf(d[k] + dd[k], 0.0)
	# 5. open edges: free outfall at Manning normal depth, q = h^(5/3) sqrt(S) / n, S = bed slope towards the outside
	if not closed:
		for i in range(1, nn - 1):
			_outfall(i, i + nn, dt)                              # j = 0 edge
			_outfall((nn - 1) * nn + i, (nn - 2) * nn + i, dt)   # j = n-1
			_outfall(i * nn, i * nn + 1, dt)                     # i = 0
			_outfall(i * nn + nn - 1, i * nn + nn - 2, dt)       # i = n-1

func _outfall(ke: int, ki: int, dt: float) -> void:
	var s := maxf((z[ki] - z[ke]) / cell, edge_min_slope)
	if s <= 0.0 or d[ke] <= 1.0e-5 or sink[ke] == 1:
		return
	var he := d[ke]
	var q := pow(he, 1.666667) * sqrt(s) / man[ke]       # m^2/s per unit width
	var out := minf(q * dt / cell, he * 0.5)             # depth removed (positivity cap)
	d[ke] = he - out
	m_edge += out * area

## Pack depth / velocity / soil moisture into RGBA8 for the terrain shader.
## R: depth/0.6 m, G,B: velocity (-3..3 m/s) as 0..1, A: soil saturation.
func encode() -> PackedByteArray:
	var nn := n
	for j in range(nn):
		for i in range(nn):
			var k := j * nn + i
			var dk := d[k]
			var qxl := qx[k - 1] if i > 0 else 0.0
			var qzl := qz[k - nn] if j > 0 else 0.0
			var depth_ref := maxf(dk, 0.004)
			var vx := clampf(0.5 * (qxl + qx[k]) / depth_ref, -3.0, 3.0)
			var vz := clampf(0.5 * (qzl + qz[k]) / depth_ref, -3.0, 3.0)
			if dk < 0.003:
				vx = 0.0
				vz = 0.0
			var o := k * 4
			image_bytes[o] = int(clampf(dk / 0.6, 0.0, 1.0) * 255.0)
			image_bytes[o + 1] = int((vx / 6.0 + 0.5) * 255.0)
			image_bytes[o + 2] = int((vz / 6.0 + 0.5) * 255.0)
			image_bytes[o + 3] = int(clampf(soil[k], 0.0, 1.0) * 255.0)
	return image_bytes

## Terrain height of every cell as little-endian float32 (R32F texture data), used by rain collision.
func height_bytes() -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(n * n * 4)
	for k in range(n * n):
		b.encode_float(k * 4, z[k])
	return b
