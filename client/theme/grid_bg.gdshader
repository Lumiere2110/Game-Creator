// 背景：ゆっくり流れるグリッドと走査線、周辺減光。
// motion_enabled を 0.0 にするとアニメーションと走査線の明滅を止める。
shader_type canvas_item;

uniform vec4 bg_color : source_color = vec4(0.02, 0.03, 0.06, 1.0);
uniform vec4 line_color : source_color = vec4(0.18, 0.89, 0.9, 0.16);
uniform float cell_size = 48.0;
uniform float scroll_speed = 6.0;
uniform float motion_enabled = 1.0;

void fragment() {
	float m = clamp(motion_enabled, 0.0, 1.0);
	float t = TIME * m;
	vec2 p = FRAGCOORD.xy + vec2(0.0, t * scroll_speed);
	vec2 g = abs(fract(p / cell_size - 0.5) - 0.5) * cell_size;
	float line = 1.0 - smoothstep(0.0, 1.2, min(g.x, g.y));
	float scan = (0.5 + 0.5 * sin(FRAGCOORD.y * 1.4 + t * 3.0)) * m;
	vec2 c = UV - 0.5;
	float vignette = clamp(1.0 - dot(c, c) * 1.6, 0.0, 1.0);
	vec3 col = mix(bg_color.rgb, line_color.rgb, line * line_color.a);
	col += line_color.rgb * scan * 0.015;
	COLOR = vec4(col * vignette, 1.0);
}
