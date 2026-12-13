-- 玩家在线路由表（login 服务内存表，单 user 节点内唯一）
-- 记录：uid -> {sid, gate_name, gate_cn, agent_name, agent_cn, update_time}
-- 顶号/下线等操作都在本 user 节点内进行，不跨节点共享
-- 使用方式：Import("game/global/gateway_route.lua")
-- 注意：热更时普通数据 table 默认保留旧内容，在线路由不丢失

-- uid -> 路由记录
RouteMap = {}

-- 登记/更新路由（覆盖写，天然支持顶号更新；sid 记录当前连接，供 logout 按连接校验注销）
function Reg(uid, gate_name, gate_cn, agent_name, agent_cn, sid)
	RouteMap[uid] = {
		uid = uid,
		sid = sid,
		gate_name = gate_name,
		gate_cn = gate_cn,
		agent_name = agent_name,
		agent_cn = agent_cn,
		update_time = os.time(),
	}
	return true
end

-- 注销路由
function UnReg(uid)
	RouteMap[uid] = nil
	return true
end

-- 查询玩家路由，不存在返回nil
function Get(uid)
	return RouteMap[uid]
end
