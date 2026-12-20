class_name WaterSim
extends RefCounted
## Shallow-water ("virtual pipe", face-flux) simulation on a local heightfield grid around the player.
## Water surface h = terrain z + depth d. Every face between two cells carries a flux q (m^2/s) driven by the
## surface-height difference (momentum update, damped). Because each face adds to one cell exactly what it
## removes from its neighbour, mass is conserved by construction; outflow per cell is limited to its own
## volume (positivity) and by a CFL cap (stability).
## Sources/sinks (all accounted in the ledger): rain, springs, infiltration (soil saturates), evaporation,
## lake cells (terrain below water level absorb water), open edges (water leaving the simulated region).
## APPROXIMATIONS: local window only (re-centres with the player; water leaving it is lost),
## accelerated hydrology time scale (rates are "game" rates, not real mm/h), springs are placed procedurally.

const G := 9.81
const WATER_LEVEL := 2.0

var n: int
var cell: float
var area: float
var origin := Vector2(1e9, 1e9)    # world XZ of the corner of cell (0,0)
var terrain: TerrainGen

var z: PackedFloat64Array          # terrain height
var d: PackedFloat64Array          # water depth (m)
var qx: PackedFloat64Array         # flux across face between (i,j) and (i+1,j), stored at (i,j)
var qz: PackedFloat64Array         # flux across face between (i,j) and (i,j+1), stored at (i,j)
var dd: PackedFloat64Array         # scratch: depth change
var soil: PackedFloat64Array       # soil saturation 0..1
var infil: PackedFloat64Array      # max infiltration rate (m/s) per cell
var spring: PackedFloat64Array     # constant inflow (m/s of depth) per cell
var sink: PackedByteArray          # 1 = lake/sea cell (absorbs water)

# options (tests switch these)
var closed := false                # true: no sinks, no open edges (pure conservation test)
var friction_base := 0.5
var friction_film := 0.03
var soil_gain := 8.0               # saturation gained per metre infiltrated
var soil_drain := 0.004            # saturation lost per second

# ledger, in m^3
var m_rain := 0.0
var m_spring := 0.0
var m_infil := 0.0
var m_evap := 0.0
var m_sink := 0.0
var m_edge := 0.0
var m_shift := 0.0                 # water dropped when the window re-centres

var image_bytes := PackedByteArray()

func _init(p_terrain: TerrainGen, p_n: int = 64, p_cell: float = 3.0) -> void:
	terrain = p_terrain
	n = p_n
	cell = p_cell
	area = cell * cell
	var c := n * n
	z = PackedFloat64Array(); z.resize(c)
	d = PackedFloat64Array(); d.resize(c)
	qx = PackedFloat64Array(); qx.resize(c)
	qz = PackedFloat64Array(); qz.resize(c)
	dd = PackedFloat64Array(); dd.resize(c)
	soil = PackedFloat64Array(); soil.resize(c)
	infil = PackedFloat64Array(); infil.resize(c)
	spring = PackedFloat64Array(); spring.resize(c)
	sink = PackedByteArray(); sink.resize(c)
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

## Compute terrain-derived arrays for the window whose corner is `new_origin` (snapped to the cell grid).
## Existing water/soil is carried over where the old and new windows overlap.
func recenter(center_xz: Vector2) -> void:
	var new_origin := Vector2(floorf(center_xz.x / cell - n * 0.5), floorf(center_xz.y / cell - n * 0.5)) * cell
	if new_origin == origin:
		return
	var old_d := d.duplicate()
	var old_soil := soil.duplicate()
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
			var ni := (terrain.normal_at(wx, wz)).y
			var slope := 1.0 - ni
			var moist := terrain.moisture_at(wx, wz, h)
			var cap := 4.0e-4 * (1.0 - 0.5 * moist)         # soil / grass
			if h < WATER_LEVEL + 2.0:
				cap = 8.0e-4                                 # sandy shore
			if slope > 0.35:
				cap = 3.0e-5                                 # rock
			infil[k] = cap
			# deterministic springs: wet, elevated, gentle ground
			var hsh := fposmod(sin(floorf(wx / cell) * 12.9898 + floorf(wz / cell) * 78.233) * 43758.5453, 1.0)
			spring[k] = 4.0e-3 if (h > 14.0 and moist > 0.5 and slope < 0.3 and hsh < 0.012 and not closed) else 0.0
			# carry state over from the old window
			var oi := i + shift_i
			var oj := j + shift_j
			if oi >= 0 and oi < n and oj >= 0 and oj < n:
				var ok := oj * n + oi
				d[k] = old_d[ok]
				soil[k] = old_soil[ok]
				qx[k] = old_qx[ok]
				qz[k] = old_qz[ok]
				kept += d[k]
			else:
				d[k] = 0.0
				soil[k] = 0.0
				qx[k] = 0.0
				qz[k] = 0.0
	if old_origin.x < 1e8:
		var before := 0.0
		for v in old_d:
			before += v
		m_shift += (before - kept) * area

func step(dt: float, rain_rate: float, evap_rate: float) -> void:
	var nn := n
	var cl := cell
	var a := area
	# 1. sources and sinks
	for k in range(nn * nn):
		if sink[k] == 1:
			m_sink += d[k] * a
			d[k] = 0.0
			continue
		var dk := d[k]
		var add := (rain_rate + spring[k]) * dt
		dk += add
		m_rain += rain_rate * dt * a
		m_spring += spring[k] * dt * a
		var cap := infil[k] * (1.0 - soil[k] * 0.92)
		var inf := minf(dk, cap * dt)
		dk -= inf
		m_infil += inf * a
		soil[k] = clampf(soil[k] + inf * soil_gain - soil[k] * soil_drain * dt, 0.0, 1.0)
		var ev := minf(dk, evap_rate * dt)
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
			var ha := z[ka] + d[ka]
			var hb := z[kb] + d[kb]
			var de := maxf(ha, hb) - maxf(z[ka], z[kb])
			var q := 0.0
			if de > 1e-5 and sink[ka] == 0 and sink[kb] == 0:
				var fr := friction_base + friction_film / maxf(de, 0.01)
				q = (qx[ka] + dt * G * de * (ha - hb) / cl) / (1.0 + fr * dt)
				var qcfl := de * cl * 0.4 / dt
				if q > 0.0:
					q = minf(q, minf(d[ka] * cl * 0.25 / dt, qcfl))
				else:
					q = -minf(-q, minf(d[kb] * cl * 0.25 / dt, qcfl))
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
			var ha2 := z[ka2] + d[ka2]
			var hb2 := z[kb2] + d[kb2]
			var de2 := maxf(ha2, hb2) - maxf(z[ka2], z[kb2])
			var q2 := 0.0
			if de2 > 1e-5 and sink[ka2] == 0 and sink[kb2] == 0:
				var fr2 := friction_base + friction_film / maxf(de2, 0.01)
				q2 = (qz[ka2] + dt * G * de2 * (ha2 - hb2) / cl) / (1.0 + fr2 * dt)
				var qcfl2 := de2 * cl * 0.4 / dt
				if q2 > 0.0:
					q2 = minf(q2, minf(d[ka2] * cl * 0.25 / dt, qcfl2))
				else:
					q2 = -minf(-q2, minf(d[kb2] * cl * 0.25 / dt, qcfl2))
			qz[ka2] = q2
			var dv2 := q2 * dt / cl
			dd[ka2] -= dv2
			dd[kb2] += dv2
	# 4. apply
	for k in range(nn * nn):
		d[k] = maxf(d[k] + dd[k], 0.0)
	# 5. open edges: a fraction of border water leaves the window
	if not closed:
		var rate := minf(0.5 * dt, 1.0)
		for i in range(nn):
			for k2 in [i, (nn - 1) * nn + i, i * nn, i * nn + nn - 1]:
				var out := d[k2] * rate
				d[k2] -= out
				m_edge += out * a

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
