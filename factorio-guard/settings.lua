-- factorio-guard v0.1.0 settings (runtime-global, server-wide)
data:extend({
  {
    type = "string-setting",
    name = "factorio-guard-whitelist",
    setting_type = "runtime-global",
    default_value = "",
    allow_blank = true,
    order = "a",
  },
  {
    type = "string-setting",
    name = "factorio-guard-default-role",
    setting_type = "runtime-global",
    allowed_values = { "visitor", "guest", "member" },
    default_value = "visitor",
    order = "b",
  },
  {
    -- cumulative online minutes before a default visitor is lifted to
    -- guest; 0 disables the rung entirely
    type = "int-setting",
    name = "factorio-guard-visitor-promote-minutes",
    setting_type = "runtime-global",
    minimum_value = 0,
    default_value = 10,
    order = "c",
  },
  {
    type = "bool-setting",
    name = "factorio-guard-zone-tool-admin-only",
    setting_type = "runtime-global",
    default_value = true,
    order = "d",
  },
  {
    type = "bool-setting",
    name = "factorio-guard-auto-promote",
    setting_type = "runtime-global",
    default_value = true,
    order = "e",
  },
  {
    type = "int-setting",
    name = "factorio-guard-promote-hours",
    setting_type = "runtime-global",
    minimum_value = 0,
    default_value = 6,
    order = "f",
  },
  {
    type = "int-setting",
    name = "factorio-guard-promote-builds",
    setting_type = "runtime-global",
    minimum_value = 0,
    default_value = 500,
    order = "g",
  },
  {
    type = "bool-setting",
    name = "factorio-guard-test-commands",
    setting_type = "runtime-global",
    default_value = false,
    order = "h",
  },
})
