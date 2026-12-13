WHANDLE = Import("game/service/wgate/module/whandle.lua")

-- 绑定玩家连接（登录服务登录成功后调用，send/call均可）
function ACCEPT.bind(id, uid, agent_name, agent_cn)
	WHANDLE.Bind(id, uid, agent_name, agent_cn)
end

-- 向玩家推送下行协议帧（agent/登录服务调用）
function ACCEPT.push(uid, proto_id, payload)
	TryCall(WHANDLE.PushToClient, uid, proto_id, payload)
end

-- 按 sid 推送下行协议帧（登录服务在连接未绑定阶段调用：登录/创角回包）
function ACCEPT.push_sid(sid, proto_id, payload)
	TryCall(WHANDLE.PushToSid, sid, proto_id, payload)
end

-- 按 sid 断开连接（登录服务校验码比对失败、非法协议时调用）
function ACCEPT.close_sid(sid, code, reason)
	TryCall(WHANDLE.CloseSid, sid, code, reason)
end

-- 踢下线（登录服务顶号时调用）
function ACCEPT.kick(uid)
	TryCall(WHANDLE.Kick, uid)
end

function RESPONSE.bind(id, uid, agent_name, agent_cn)
	return WHANDLE.Bind(id, uid, agent_name, agent_cn)
end

-- 查询在线连接数（登录服务最小连接仲裁用）
function RESPONSE.gate_count()
	return WHANDLE.GetGateCount()
end