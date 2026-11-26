// Firefox (firefox-esr) software rendering for GM1901.
// The display/GPU stack is unstable under load (IOMMU/DPU faults, GPU resets),
// so keep Firefox off the GPU. Install as <profile>/user.js.
user_pref("gfx.webrender.software", true);
user_pref("gfx.webrender.software.opengl", false);
user_pref("gfx.webrender.all", false);
user_pref("gfx.canvas.accelerated", false);
user_pref("layers.acceleration.disabled", true);
user_pref("webgl.disabled", true);
user_pref("media.hardware-video-decoding.enabled", false);
user_pref("media.ffmpeg.vaapi.enabled", false);