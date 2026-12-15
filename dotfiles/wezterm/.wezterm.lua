local wezterm = require("wezterm")
local config = wezterm.config_builder()

-- Nerd Font required for oh-my-posh theme glyphs
config.font = wezterm.font("Hack Nerd Font Mono")
config.font_size = 14.0

return config
