-- 账号/角色落库模块（区服库：config 的 database_info，如 server1）
-- 落库方式：直连 MySQL（参考 game/global/gateway_route.lua 的中心库直连模式）
-- 表结构见 tool/script/database/game_create.sh；模块首次加载时自动 create if not exists
-- 约定：一账号一角色，账号与角色共享同一个 uid（uid 由登录服务 util.core.new_uid 生成）

local skynet = require "skynet"
local mysql = require "skynet.db.mysql"
local sformat = string.format
local mquote = mysql.quote_sql_str

local DATABASE = assert(load("return " .. skynet.getenv("database_info"))())

local DB = false

-- 获取区服库连接（协程会阻塞；断线后自动重连）
local function GetDb()
	if DB then
		return true, DB
	end
	local db = mysql.connect({
		host = DATABASE.dbhost,
		port = DATABASE.dbport,
		database = DATABASE.dbname,
		user = DATABASE.dbuser,
		password = DATABASE.dbpasswd,
		max_pack_size = 2^30,
		on_connect = function (conn)
			conn:query("set charset utf8")
		end,
	})
	if not db then
		return false, sformat("player_db connect mysql(%s:%s) dbname:%s error!",
			DATABASE.dbhost, DATABASE.dbport, DATABASE.dbname)
	end
	DB = db
	return true, DB
end

-- 建表（Import 首次加载本模块时自动调用）
function __init__()
	local isOk, db = GetDb()
	if not isOk then
		-- 区服库暂不可用时不阻塞服务启动，GetDb 后续会自行重连
		_ERROR_F("%s", db)
		return
	end

	db:query([[
		create table if not exists account (
			uid varchar(64) not null comment '玩家uid（登录服务生成，全平台唯一）',
			account varchar(64) not null comment '账号',
			password varchar(64) not null comment '密码（demo明文，正式项目需加盐哈希）',
			create_time int unsigned not null default 0 comment '创建时间',
			primary key (uid),
			unique key uk_account (account)
		) engine=InnoDB default charset=utf8
	]])

	db:query([[
		create table if not exists role (
			uid varchar(64) not null comment '玩家uid（同账号uid，一账号一角色）',
			account varchar(64) not null comment '所属账号',
			role_name varchar(64) not null comment '角色名',
			sex int not null default 0 comment '性别 1男 2女',
			level int not null default 1 comment '等级',
			create_time int unsigned not null default 0 comment '创建时间',
			primary key (uid),
			unique key uk_role_name (role_name),
			key idx_account (account)
		) engine=InnoDB default charset=utf8
	]])
end

-- 按账号查账号记录，不存在返回 nil
function GetAccount(account)
	local isOk, db = GetDb()
	if not isOk then
		return
	end
	local res = db:query(sformat("select uid, account, password from account where account = %s", mquote(account)))
	if not res or res.badresult or #res <= 0 then
		return
	end
	return res[1]
end

-- 注册账号（uid 由调用方经 util.core.new_uid 生成），返回是否成功
function CreateAccount(uid, account, password)
	local isOk, db = GetDb()
	if not isOk then
		return false
	end
	local res = db:query(sformat("insert into account(uid, account, password, create_time) values(%s, %s, %s, %d)",
		mquote(uid), mquote(account), mquote(password), os.time()))
	if not res or res.badresult then
		return false
	end
	return true
end

-- 查询账号下角色列表（无角色返回空表）
function GetRoleList(uid)
	local isOk, db = GetDb()
	if not isOk then
		return {}
	end
	local res = db:query(sformat("select uid, role_name, sex, level from role where uid = %s", mquote(uid)))
	if not res or res.badresult then
		return {}
	end
	return res
end

-- 按角色名查角色，不存在返回 nil（创角重名校验）
function GetRoleByName(roleName)
	local isOk, db = GetDb()
	if not isOk then
		return
	end
	local res = db:query(sformat("select uid from role where role_name = %s", mquote(roleName)))
	if not res or res.badresult or #res <= 0 then
		return
	end
	return res[1]
end

-- 创建角色，返回是否成功（重名由唯一索引兜底）
function CreateRole(uid, account, roleName, sex)
	local isOk, db = GetDb()
	if not isOk then
		return false
	end
	local res = db:query(sformat(
		"insert into role(uid, account, role_name, sex, level, create_time) values(%s, %s, %s, %d, 1, %d)",
		mquote(uid), mquote(account), mquote(roleName), sex, os.time()))
	if not res or res.badresult then
		return false
	end
	return true
end
