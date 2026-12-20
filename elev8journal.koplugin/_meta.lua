-- _meta.lua
-- Tells KOReader the plugin's name and description (shown in
-- Settings > More tools > Plugin management).
local _ = require("gettext")
return {
    name = "elev8journal",           -- must match the folder name before ".koplugin"
    fullname = _("Elev8 Journal"),
    description = _([[Elev8 Journal: an offline mood & reflection journal by Elev8 Systems. Pick a mood (1-5), answer a few reflection prompts, and save entries as daily Markdown files plus a master JSON log in /mnt/us/documents/journal/.]]),
}
