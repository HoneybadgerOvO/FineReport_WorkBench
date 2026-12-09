-- ============================================================
-- 00_create_database.sql
-- 创建商业公司报表系统测试数据库 biz_report
-- 适用版本：MySQL 8.0.16+
-- ============================================================

SET NAMES utf8mb4;

DROP DATABASE IF EXISTS biz_report;

CREATE DATABASE biz_report
    DEFAULT CHARACTER SET utf8mb4
    COLLATE utf8mb4_0900_ai_ci;
