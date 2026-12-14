-- Entry point for the explorer: rex do ctl.lua --args '{"cmd":...}'
local args = rex.args
local panes = dofile(args.plugin .. "/plugin/panes.lua")

if args.cmd == "editor" then return panes.editor(args) end
if args.cmd == "focus" then return panes.focus(args.block) end
if args.cmd == "fit" then return panes.fit(args) end
if args.cmd == "toggle" then return panes.toggle(args.block, args) end
error("rex-files: unknown command " .. tostring(args.cmd), 0)
