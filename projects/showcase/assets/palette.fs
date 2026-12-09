#version 330

// A palette swap: remap the frame's luminance between two uniform colours.
//
// The two uniforms are the contract.  If `paletteDark`/`paletteLight` are never
// uploaded the shader still compiles and still draws -- everything collapses to
// whatever the uniforms default to -- which is exactly why `std/render/material`
// reports unresolved names and the gate asserts a colour rather than "a shader
// was bound".
in vec2 fragTexCoord;
in vec4 fragColor;

uniform sampler2D texture0;
uniform vec4 colDiffuse;
uniform vec4 paletteDark;
uniform vec4 paletteLight;
uniform float strength;

out vec4 finalColor;

void main()
{
    vec4 texel = texture(texture0, fragTexCoord) * colDiffuse * fragColor;
    float luma = dot(texel.rgb, vec3(0.299, 0.587, 0.114));
    vec3 graded = mix(paletteDark.rgb, paletteLight.rgb, luma);
    // Strength 0 leaves the frame alone, 1 replaces it.  A caller animating this
    // one number gets a fade between the game and its palette.
    finalColor = vec4(mix(texel.rgb, graded, strength), texel.a);
}
