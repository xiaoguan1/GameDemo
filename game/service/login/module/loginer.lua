-- 登录/创角流程处理模块（login 服务内使用）
-- 连接建立后、绑定前，wgate 将玩家上行协议统一转交 login 服务（CLIENT_ACCEPT.login），
-- 本模块按协议名分发：login 登录 / create_role 创角。
-- 连接校验码（config 的 player_captcha_code）比对失败直接断开 websocket 连接，避免非法连接进入登录流程。

local skynet = require "skynet"
local util = require "util.core"
local sfind = string.find

local SERVER_ID = assert(tonumber(skynet.getenv("server_id")))
-- 玩家链接网关的固定校验码（未配置则所有连接比对失败）
local PLAYER_CAPTCHA_CODE = skynet.getenv("player_captcha_code")

-- 业务错误码（与 protocol/protos/login.proto 的 code 字段约定一致）
local LOGIN_CODE_OK = 0				-- 登录成功
local LOGIN_CODE_ACCOUNT_ERR = 1	-- 账号或密码错误
local LOGIN_CODE_NO_ROLE = 2		-- 无角色，需创角
local CREATE_CODE_ACCOUNT_ERR = 1	-- 账号或密码错误
local CREATE_CODE_NAME_EXIST = 2	-- 角色名已存在
local CREATE_CODE_HAS_ROLE = 3		-- 该账号已有角色
local CREATE_CODE_NAME_ERR = 4		-- 角色名非法

-- 角色名规则：2~16 字节，首尾不为空格
local function CheckRoleName(roleName)
	if not roleName or #roleName < 2 or #roleName > 16 then
		return false
	end
	if sfind(roleName, "^%s") or sfind(roleName, "%s$") then
		return false
	end
	return true
end

-- 给指定网关实例上的连接下发协议帧（按 sid 推送，连接未绑定阶段使用）
local function PushToSid(gateName, sid, protoName, data)
	local body = PROTO.Body(protoName)
	if not body or not body.response then
		return false
	end
	local out, err = PROTO.EncodeResponse(protoName, data)
	if not out then
		_ERROR_F("loginer push_sid encode proto:%s err:%s", protoName, tostring(err))
		return false
	end
	TryCall(PROXYSVR.GetProxy(gateName, SELF_CLUSTERNAME, "lua").send, "push_sid", sid, body.id, out)
	return true
end

-- 断开连接（校验码比对失败、非法协议等场景）
local function CloseSid(gateName, sid, code, reason)
	TryCall(PROXYSVR.GetProxy(gateName, SELF_CLUSTERNAME, "lua").send, "close_sid", sid, code, reason)
end

-- 校验连接校验码：与 config 的固定校验码比对，失败断开连接并返回 false
local function CheckCaptcha(gateName, sid, captcha)
	if captcha == PLAYER_CAPTCHA_CODE then
		return true
	end
	_WARN_F("player captcha check fail, sid:%s captcha:%s, close connection", sid, tostring(captcha))
	CloseSid(gateName, sid, 4001, "captcha error")
	return false
end

-- 校验账号密码：账号不存在则自动注册（demo：首次登录即注册）
-- uid 由 util.core.new_uid 生成（仅登录服务可调用，见 login.lua 中 set_checkuid_service）
-- 返回 isOk, uid；密码错误返回 false
local function CheckAccount(account, password)
	local row = PLAYER_DB.GetAccount(account)
	if not row then
		local uid = util.new_uid(SERVER_ID, skynet.self())
		if not PLAYER_DB.CreateAccount(uid, account, password) then
			_ERROR_F("create account fail, account:%s", account)
			return false
		end
		_INFO_F("register account:%s -> uid:%s", account, uid)
		return true, uid
	end
	if row.password ~= password then
		return false
	end
	return true, row.uid
end

-- 处理未绑定连接的上行协议（wgate 转交，按协议名分发）
function OnClientMsg(id, gateName, protoId, payload)
	local name = PROTO.NameById(protoId)
	if name == "login" then
		return OnLogin(id, gateName, payload)
	elseif name == "create_role" then
		return OnCreateRole(id, gateName, payload)
	end
	-- 未绑定期只允许登录/创角协议
	_WARN_F("loginer recv invalid proto:%s sid:%s, close connection", tostring(name), id)
	CloseSid(gateName, id, 4000, "invalid proto")
end

-- 登录：校验码比对 -> 账号校验（不存在自动注册）-> 返回角色列表
-- 有角色：绑定连接并回包 code=0；无角色：回包 code=2 引导创角（不绑定）
function OnLogin(id, gateName, payload)
	local req, err = PROTO.DecodeRequest("login", payload)
	if not req then
		_ERROR_F("loginer decode login fail, sid:%s err:%s", id, tostring(err))
		CloseSid(gateName, id, 4000, "decode error")
		return
	end
	if not CheckCaptcha(gateName, id, req.captcha) then
		return
	end

	local isOk, uid = CheckAccount(req.account, req.password)
	if not isOk then
		PushToSid(gateName, id, "login", { code = LOGIN_CODE_ACCOUNT_ERR })
		return
	end

	local roleList = PLAYER_DB.GetRoleList(uid)
	if #roleList <= 0 then
		PushToSid(gateName, id, "login", { code = LOGIN_CODE_NO_ROLE, uid = uid })
		return
	end

	-- 绑定网关连接 + 登记 agent + 顶号 + 登记全局路由（公共收尾见 login/global.lua）
	if not FinishLoginBind(id, uid, gateName) then
		return
	end
	PushToSid(gateName, id, "login", { code = LOGIN_CODE_OK, uid = uid, role_list = roleList })
	_INFO_F("login ok, uid:%s account:%s", uid, req.account)
end

-- 创角：校验码比对 -> 账号校验 -> 重名/已有角色校验 -> 角色落库 -> 绑定连接
function OnCreateRole(id, gateName, payload)
	local req, err = PROTO.DecodeRequest("create_role", payload)
	if not req then
		_ERROR_F("loginer decode create_role fail, sid:%s err:%s", id, tostring(err))
		CloseSid(gateName, id, 4000, "decode error")
		return
	end
	if not CheckCaptcha(gateName, id, req.captcha) then
		return
	end

	local isOk, uid = CheckAccount(req.account, req.password)
	if not isOk then
		PushToSid(gateName, id, "create_role", { code = CREATE_CODE_ACCOUNT_ERR })
		return
	end

	if not CheckRoleName(req.role_name) then
		PushToSid(gateName, id, "create_role", { code = CREATE_CODE_NAME_ERR })
		return
	end
	if PLAYER_DB.GetRoleByName(req.role_name) then
		PushToSid(gateName, id, "create_role", { code = CREATE_CODE_NAME_EXIST })
		return
	end
	local roleList = PLAYER_DB.GetRoleList(uid)
	if #roleList > 0 then
		PushToSid(gateName, id, "create_role", { code = CREATE_CODE_HAS_ROLE })
		return
	end

	local sex = req.sex or 0
	if not PLAYER_DB.CreateRole(uid, req.account, req.role_name, sex) then
		_ERROR_F("create role fail, uid:%s role_name:%s", uid, req.role_name)
		CloseSid(gateName, id, 4000, "create role fail")
		return
	end

	if not FinishLoginBind(id, uid, gateName) then
		return
	end
	PushToSid(gateName, id, "create_role", {
		code = 0,
		role = { uid = uid, role_name = req.role_name, sex = sex, level = 1 },
	})
	_INFO_F("create role ok, uid:%s account:%s role_name:%s", uid, req.account, req.role_name)
end
