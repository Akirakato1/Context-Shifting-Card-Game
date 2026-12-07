shader_type canvas_item;

varying vec3 key_tint;

void vertex() {
	key_tint = COLOR.rgb;
}

void fragment() {
	if (any(lessThan(key_tint, vec3(1.0)))) {
		vec3 artwork = texture(TEXTURE, UV).rgb;
		float lightness = max(artwork.r, max(artwork.g, artwork.b));
		vec3 highlight = key_tint * mix(0.68, 1.0, lightness);
		COLOR.rgb = mix(artwork, highlight, 0.76);
	}
}
