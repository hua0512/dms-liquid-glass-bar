// The frost blur of the wallpaper behind the glass, as a pass of its own over a small, downscaled
// copy. It only runs when the wallpaper picture or the frost changes, so the glass itself (which
// also redraws for the pointer light and the show/hide animation) needs one sample per pixel.
#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 radius; // blur radius, as a fraction of the area
} ubuf;

layout(binding = 1) uniform sampler2D source;

// Gaussian-weighted Vogel disk: 24 taps, with offsets and weights evaluated ahead of time.
void main() {
    vec2 uv = qt_TexCoord0;
    vec2 k = ubuf.radius;
    vec3 acc = vec3(0.0);
    acc += texture(source, uv + vec2(0.144337567, 0.000000000) * k).rgb * 0.949249759;
    acc += texture(source, uv + vec2(-0.184342220, 0.168872574) * k).rgb * 0.855345327;
    acc += texture(source, uv + vec2(0.028216531, -0.321512821) * k).rgb * 0.770730381;
    acc += texture(source, uv + vec2(0.232351428, 0.303061293) * k).rgb * 0.694485960;
    acc += texture(source, uv + vec2(-0.426393447, -0.075422997) * k).rgb * 0.625784010;
    acc += texture(source, uv + vec2(0.403917096, -0.256938993) * k).rgb * 0.563878393;
    acc += texture(source, uv + vec2(-0.135102365, 0.502574059) * k).rgb * 0.508096782;
    acc += texture(source, uv + vec2(-0.257654859, -0.496098754) * k).rgb * 0.457833362;
    acc += texture(source, uv + vec2(0.559007984, 0.204148820) * k).rgb * 0.412542245;
    acc += texture(source, uv + vec2(-0.581554660, 0.240057308) * k).rgb * 0.371731547;
    acc += texture(source, uv + vec2(0.280347776, -0.599086909) * k).rgb * 0.334958043;
    acc += texture(source, uv + vec2(0.207169872, 0.660490205) * k).rgb * 0.301822354;
    acc += texture(source, uv + vec2(-0.624412405, -0.361859755) * k).rgb * 0.271964609;
    acc += texture(source, uv + vec2(0.732506831, -0.161039569) * k).rgb * 0.245060539;
    acc += texture(source, uv + vec2(-0.447037518, 0.635864863) * k).rgb * 0.220817951;
    acc += texture(source, uv + vec2(-0.103276014, -0.796973901) * k).rgb * 0.198973559;
    acc += texture(source, uv + vec2(0.634013451, 0.534347213) * k).rgb * 0.179290121;
    acc += texture(source, uv + vec2(-0.853183369, 0.035281807) * k).rgb * 0.161553864;
    acc += texture(source, uv + vec2(0.622331776, -0.619303232) * k).rgb * 0.145572165;
    acc += texture(source, uv + vec2(-0.041636411, 0.900425682) * k).rgb * 0.131171454;
    acc += texture(source, uv + vec2(-0.592150676, -0.709594422) * k).rgb * 0.118195332;
    acc += texture(source, uv + vec2(0.938032059, 0.126210892) * k).rgb * 0.106502871;
    acc += texture(source, uv + vec2(-0.794792670, 0.552996032) * k).rgb * 0.095967086;
    acc += texture(source, uv + vec2(0.217183078, -0.965400527) * k).rgb * 0.086473552;
    fragColor = vec4(acc * 0.113533135, 1.0) * ubuf.qt_Opacity;
}
