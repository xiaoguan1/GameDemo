-- 登录服务：每 user 节点默认启动，负责本节点玩家登录绑定、网关/agent 分配与全局路由登记

local skynet = require "skynet"
require "skynet.manager"
local util = require "util.core"

CLIENT_ACCEPT = {}
CLIENT_RESPONSE = {}

ACCEPT = {}
RESPONSE = {}

skynet.register_protocol {
	name = "client",
	id = skynet.PTYPE_CLIENT,
	unpack = skynet.unpack,
	pack = skynet.pack,
	dispatch = function (session, _, command, ...)
		local f
		if session == 0 then
			f = assert(CLIENT_ACCEPT[command], command)
			f(...)
		else
			f = assert(CLIENT_RESPONSE[command], command)
			skynet.retpack(f(...))
		end
	end
}

skynet.start(function ()
	dofile "./game/global/log.lua"

	-- 玩家 uid 生成接口注册（util.core 只允许登录服务调用 new_uid，见 tool/cplugins/util.c）
	-- 正式项目重启时应先从库中恢复上次的 uid serial 并 util.set_max_uid_serial(serial)，防止重启后 uid 碰撞（demo 未接入）
	util.set_checkuid_service(skynet.self())

	skynet.dispatch("lua", function (session, _, command, ...)
		local f
		if session == 0 then
			f = assert(ACCEPT[command], command)
			f(...)
		else
			f = assert(RESPONSE[command], command)
			skynet.retpack(f(...))
		end
	end)

	dofile "game/service/login/global.lua"
	_INFO_F("login start ok")
end)
