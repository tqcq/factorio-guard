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
    default_value = "guest",
    order = "b",
  },
  {
    type = "bool-setting",
    name = "factorio-guard-zone-tool-admin-only",
    setting_type = "runtime-global",
    default_value = true,
    order = "c",
  },
  {
    type = "bool-setting",
    name = "factorio-guard-auto-promote",
    setting_type = "runtime-global",
    default_value = true,
    order = "d",
  },
  {
    type = "int-setting",
    name = "factorio-guard-promote-hours",
    setting_type = "runtime-global",
    minimum_value = 0,
    default_value = 6,
    order = "e",
  },
  {
    type = "int-setting",
    name = "factorio-guard-promote-builds",
    setting_type = "runtime-global",
    minimum_value = 0,
    default_value = 500,
    order = "f",
  },
})
