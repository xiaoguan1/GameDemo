#!/bin/bash

dbname=$1

if [ "X$dbname" = "X" ]; then
	echo "input dbname"
	exit
fi

######################create db######################
mysql -hlocalhost -uroot -proot << EOF 2>/dev/null
DROP DATABASE if exists $dbname;
CREATE DATABASE $dbname default charset utf8mb4 COLLATE utf8mb4_general_ci;
EOF
[ $? -eq 0 ] && echo "create database: $dbname" || echo "exists database: $dbname";


######################create table######################
mysql -hlocalhost -uroot -proot $dbname << EOF 2>/dev/null
CREATE TABLE module (
	mod_name varchar(128) NOT NULL COMMENT '模块名',
	data LONGTEXT NOT NULL COMMENT '模块数据',
	PRIMARY KEY (mod_name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8;
EOF
[ $? -eq 0 ] && echo "create table: module" || echo "exists table: module";


######################create table######################
mysql -hlocalhost -uroot -proot $dbname << EOF 2>/dev/null
CREATE TABLE account (
	uid varchar(64) NOT NULL COMMENT '玩家uid（登录服务生成，单user节点唯一）',
	account varchar(64) NOT NULL COMMENT '账号',
	password varchar(64) NOT NULL COMMENT '密码（demo明文，正式项目需加盐哈希）',
	create_time int unsigned NOT NULL DEFAULT 0 COMMENT '创建时间',
	PRIMARY KEY (uid),
	UNIQUE KEY uk_account (account)
) ENGINE=InnoDB DEFAULT CHARSET=utf8;
EOF
[ $? -eq 0 ] && echo "create table: account" || echo "exists table: account";

######################create table######################
mysql -hlocalhost -uroot -proot $dbname << EOF 2>/dev/null
CREATE TABLE role (
	uid varchar(64) NOT NULL COMMENT '玩家uid（同账号uid，一账号一角色）',
	account varchar(64) NOT NULL COMMENT '所属账号',
	role_name varchar(64) NOT NULL COMMENT '角色名',
	sex int NOT NULL DEFAULT 0 COMMENT '性别 1男 2女',
	level int NOT NULL DEFAULT 1 COMMENT '等级',
	create_time int unsigned NOT NULL DEFAULT 0 COMMENT '创建时间',
	PRIMARY KEY (uid),
	UNIQUE KEY uk_role_name (role_name),
	KEY idx_account (account)
) ENGINE=InnoDB DEFAULT CHARSET=utf8;
EOF
[ $? -eq 0 ] && echo "create table: role" || echo "exists table: role";


