-- nh.soluna — Minimal Soluna entry point (shared by main.game and debug.game).
-- Configures module search path and delegates lifecycle & screens to app.lua.
local package <const> = package
package.path = "src/?.lua;src/?/init.lua;" .. package.path

local require <const> = require
local app <const> = require "app"

global <const> none

local args <const> = ...
return app.new(args)
