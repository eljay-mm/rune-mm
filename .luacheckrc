std = "lua51"
globals = { "rune" }
-- Plugins use many short-lived locals and ctx args that are intentionally unused.
ignore = { "211", "212", "213", "214", "411", "412", "512", "611" }
-- Allow long lines in data tables.
max_line_length = false