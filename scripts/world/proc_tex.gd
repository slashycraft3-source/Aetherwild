class_name ProcTex
extends RefCounted
## Runtime-generated, seamlessly tiling noise textures (no external image assets needed).
## Approximation: these are procedural stand-ins, not scanned PBR texture sets.

static func noise_image(p_seed: int, freq: float, octaves: int, size: int) -> Image:
	var n := FastNoiseLite.new()
	n.seed = p_seed
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	n.frequency = freq
	return n.get_seamless_image(size, size, false, false, 0.1, true)

static func to_texture(img: Image) -> ImageTexture:
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

static func noise_texture(p_seed: int, freq: float, octaves: int, size: int) -> ImageTexture:
	return to_texture(noise_image(p_seed, freq, octaves, size))

static func normal_texture(p_seed: int, freq: float, octaves: int, size: int, strength: float) -> ImageTexture:
	var img := noise_image(p_seed, freq, octaves, size)
	img.bump_map_to_normal_map(strength)
	return to_texture(img)
