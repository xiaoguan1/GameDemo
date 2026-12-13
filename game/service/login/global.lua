local skynet = require "skynet"

PROXYSVR = Import("game/global/rpc/proxysvr.lua")
GATEWAY_ROUTE = Import("game/global/gateway_route.lua")
PROTO = Import("game/global/proto.lua")
PLAYER_DB = Import("game/service/login/module/player_db.lua")
LOGINER = Import("game/service/login/module/loginer.lua")
assert(CLIENT_ACCEPT)

-- agent 多实例命名规则（与 startup/main.lua 保持一致：.AGENT、.AGENT2、.AGENT3...）
local function AgentName(i)
	if i == 1 then
		return ".AGENT"
	end
	return ".AGENT" .. i
end

-- 在线 agent 实例集合与扩容游标（存内存；login 重启后重置为底座数量，可接受）
local agent_default_num = tonumber(skynet.getenv("agent_default_num")) or 8
local agent_max_player = tonumber(skynet.getenv("agent_max_player")) or 50
local AGENT_LIVE = {}
local AGENT_NEXT_INDEX = agent_default_num + 1
for i = 1, agent_default_num do
	AGENT_LIVE[i] = i
end

-- 动态扩容：新建一个 agent 实例并命名注册
local function ExtendAgent(cn)
	local next_index = AGENT_NEXT_INDEX
	local id = skynet.newservice("agent", next_index)
	if not id then
		_ERROR_F("extend agent index:%s fail", next_index)
		return
	end
	skynet.name(AgentName(next_index), id)
	AGENT_LIVE[#AGENT_LIVE + 1] = next_index
	AGENT_NEXT_INDEX = next_index + 1
	_INFO_F("extend agent:%s", AgentName(next_index))
	return AgentName(next_index)
end

-- 最小连接仲裁：选当前节点里玩家数最少的未满 agent（全满则扩容；死实例惰性剔除）
local function PickAgent(cn)
	local min_name, min_count
	local live = {}
	for _, idx in ipairs(AGENT_LIVE) do
		local name = AgentName(idx)
		local isOk, count = TryCall(PROXYSVR.GetProxy(name, cn, "lua").call, "player_count")
		if not isOk or type(count) ~= "number" then
			-- 惰性剔除：服务已退出，不再参与仲裁
			_WARN_F("agent:%s not alive, remove from live", name)
		else
			live[#live + 1] = idx
			if count < agent_max_player and (not min_count or count < min_count) then
				min_name, min_count = name, count
			end
		end
	end
	AGENT_LIVE = live
	if min_name then
		return min_name
	end
	-- 所有存活实例均满载（或已无存活实例），横向扩展新实例
	return ExtendAgent(cn)
end

-- 登录/创角成功后的公共收尾：选 agent -> 绑定网关连接 -> 登记 agent -> 顶号踢旧 -> 登记全局路由
-- 返回是否绑定成功；失败时按 sid 断开该连接（供 module/loginer.lua 调用）
function FinishLoginBind(id, uid, gate_name)
	local cn = SELF_CLUSTERNAME

	-- 选玩家逻辑服 agent（最小连接，满载自动扩容）
	local agent_name = PickAgent(cn)
	if not agent_name then
		_ERROR_F("finish bind fail, uid:%s pick agent error", uid)
		TryCall(PROXYSVR.GetProxy(gate_name, cn, "lua").send, "close_sid", id, 4000, "pick agent fail")
		return false
	end

	-- 1. 绑定网关连接（agent_name 写入网关侧 sinfo，上行消息转发到该 agent）
	local isOk, isBind = TryCall(PROXYSVR.GetProxy(gate_name, cn, "lua").call, "bind", id, uid, agent_name, cn)
	if not isOk or not isBind then
		_ERROR_F("finish bind fail, uid:%s bind gate:%s error", uid, gate_name)
		TryCall(PROXYSVR.GetProxy(gate_name, cn, "lua").send, "close_sid", id, 4000, "bind gate fail")
		return false
	end

	-- 2. 登记玩家到 agent（记录其所在网关；上行链路 wgate->agent 统一走 client 协议）
	TryCall(PROXYSVR.GetProxy(agent_name, cn, "client").send, "bind", uid, gate_name, cn)

	-- 3. 顶号：旧路由存在则踢掉旧连接（logout 按 sid 校验，不会误删新路由）
	local ok2, oldRoute = TryCall(GATEWAY_ROUTE.Get, uid)
	if ok2 and oldRoute then
		TryCall(PROXYSVR.GetProxy(oldRoute.gate_name, oldRoute.gate_cn, "lua").send, "kick", uid)
	end

	-- 4. 登记全局路由（中心库，记录当前连接 sid 供 logout 校验）
	TryCall(GATEWAY_ROUTE.Reg, uid, gate_name, cn, agent_name, cn, id)

	_INFO_F("bind ok uid:%s gate:%s agent:%s sid:%s", uid, gate_name, agent_name, id)
	return true
end

-- 玩家上行协议入口：连接未绑定期 wgate 将上行协议统一转交到这里
-- （验证码请求 -> 验证码校验 -> 登录/创角 -> 绑定网关与 agent）
-- id: sockid, uid/url: 握手信息（demo 保留，身份以登录协议账号为准）
-- proto_id/payload: 协议帧内容, gate_name: 转发该消息的网关实例（回包/断开按 sid 定位）
function CLIENT_ACCEPT.login(id, uid, url, proto_id, payload, gate_name)
	LOGINER.OnClientMsg(id, gate_name, proto_id, payload)
end

-- 玩家下线：wgate 连接断开时通知，校验后注销路由
-- sid 为断开连接的 sockid；仅当断开的是当前路由对应连接才注销（避免顶号后旧连接误删新路由）
function CLIENT_ACCEPT.logout(uid, gate_name, gate_cn, sid)
	local isOk, route = TryCall(GATEWAY_ROUTE.Get, uid)
	if not isOk or not route then
		-- 没有路由信息，无需处理
		return
	end

	local isCurrent = route.sid == sid
	if route.sid == 0 and route.gate_name == gate_name and route.gate_cn == gate_cn then
		-- 兼容旧路由数据（无 sid 字段），按网关比对兜底
		isCurrent = true
	end
	if isCurrent then
		TryCall(GATEWAY_ROUTE.UnReg, uid)
		TryCall(PROXYSVR.GetProxy(route.agent_name, route.agent_cn, "client").send, "unbind", uid)
	end
end

-- agent 空实例缩容主动退出通知（agent→login 管理消息，走 lua 协议），从仲裁表剔除，避免仲裁到已死实例
function ACCEPT.agent_exit(agent_index)
	agent_index = tonumber(agent_index)
	if not agent_index then
		return
	end
	for i, idx in ipairs(AGENT_LIVE) do
		if idx == agent_index then
			table.remove(AGENT_LIVE, i)
			_INFO_F("agent:%s exit, remove from live", AgentName(agent_index))
			return
		end
	end
end
