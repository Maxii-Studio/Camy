-- ============================================================================
-- Camy v1.1.0 - Schema database completo (MySQL 8 / MariaDB 10.4+)
-- ============================================================================
-- Importa questo file nel tuo database, OPPURE lascia
-- Config.Database.autoCreateTable = true e Camy crea le tabelle da sola
-- all'avvio (stesso schema, senza viste/procedure/seed).
--
-- Tabelle:
--   camy_migrations        versioni schema applicate
--   camy_cameras           telecamere fisse (autovelox/CCTV) da DB
--   camy_photos            foto scattate (manuali, autovelox, telefono)
--   camy_speed_violations  violazioni autovelox
--   camy_presets           preset camera sincronizzati per giocatore
--   camy_settings          impostazioni globali/per giocatore (JSON)
--   camy_audit_log         registro azioni (admin, violazioni, preset...)
-- Viste: camy_recent_violations, camy_violation_stats_by_camera,
--        camy_violation_stats_by_player, camy_photo_stats
-- ============================================================================

SET NAMES utf8mb4;
SET time_zone = '+00:00';

-- ----------------------------------------------------------------------------
-- Migrazioni versionate
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `camy_migrations` (
    `version`    VARCHAR(20)  NOT NULL,               -- es. '1.1.0'
    `name`       VARCHAR(120) NOT NULL DEFAULT '',
    `applied_at` TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`version`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT IGNORE INTO `camy_migrations` (`version`, `name`) VALUES
    ('1.0.0', 'camy_photos iniziale'),
    ('1.1.0', 'autovelox, preset DB, settings, audit log, viste statistiche');

-- ----------------------------------------------------------------------------
-- Telecamere fisse (autovelox / CCTV). Le camera da config.lua NON stanno
-- qui: vengono unite a runtime dal server (id 'cfg:<nome>').
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `camy_cameras` (
    `id`                  INT UNSIGNED NOT NULL AUTO_INCREMENT,
    `name`                VARCHAR(64)  NOT NULL,      -- slug univoco
    `label`               VARCHAR(120) NOT NULL DEFAULT '',
    `kind`                ENUM('speedcam','cctv') NOT NULL DEFAULT 'speedcam',
    `pos_x`               DOUBLE NOT NULL,
    `pos_y`               DOUBLE NOT NULL,
    `pos_z`               DOUBLE NOT NULL,
    `heading`             FLOAT NULL DEFAULT NULL,    -- orientamento camera
    `zone`                VARCHAR(32) NOT NULL DEFAULT 'urban', -- residential|urban|rural|highway
    `speed_limit`         SMALLINT UNSIGNED NULL DEFAULT NULL,  -- NULL = limite di zona
    `radius`              FLOAT NOT NULL DEFAULT 25.0,          -- raggio rilevamento (m)
    `tolerance_kmh`       SMALLINT UNSIGNED NULL DEFAULT NULL,  -- NULL = config
    `direction`           FLOAT NULL DEFAULT NULL,    -- heading veicoli controllati, NULL = entrambi
    `direction_tolerance` FLOAT NOT NULL DEFAULT 45.0,
    `cooldown_seconds`    INT UNSIGNED NULL DEFAULT NULL,       -- NULL = config
    `enabled`             TINYINT(1) NOT NULL DEFAULT 1,
    `blip_enabled`        TINYINT(1) NOT NULL DEFAULT 1,
    `created_by`          VARCHAR(80) NOT NULL DEFAULT '',      -- identifier admin
    `created_at`          TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `updated_at`          TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
                              ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uq_camy_cameras_name` (`name`),
    KEY `idx_camy_cameras_enabled_zone` (`enabled`, `zone`),
    KEY `idx_camy_cameras_kind` (`kind`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- Foto. Colonne legacy coords/rotation (stringa "x,y,z") mantenute per
-- compatibilita v1.0.0; pos_*/rot_* sono la forma interrogabile.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `camy_photos` (
    `id`           BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `identifier`   VARCHAR(80)  NOT NULL,             -- license:... del giocatore
    `player_name`  VARCHAR(80)  NOT NULL DEFAULT '',
    `image_url`    VARCHAR(1024) NOT NULL,
    `coords`       VARCHAR(128) NOT NULL DEFAULT '',  -- legacy "x,y,z"
    `rotation`     VARCHAR(128) NOT NULL DEFAULT '',  -- legacy "pitch,roll,yaw"
    `pos_x`        DOUBLE NULL DEFAULT NULL,
    `pos_y`        DOUBLE NULL DEFAULT NULL,
    `pos_z`        DOUBLE NULL DEFAULT NULL,
    `rot_x`        FLOAT NULL DEFAULT NULL,
    `rot_y`        FLOAT NULL DEFAULT NULL,
    `rot_z`        FLOAT NULL DEFAULT NULL,
    `fov`          FLOAT NOT NULL DEFAULT 50,
    `mode`         VARCHAR(32) NOT NULL DEFAULT 'freecam',
    `street`       VARCHAR(160) NOT NULL DEFAULT '',
    `zone`         VARCHAR(64) NOT NULL DEFAULT '',
    `framed_type`  VARCHAR(16) NOT NULL DEFAULT '',   -- vehicle|ped|''
    `framed_model` VARCHAR(64) NOT NULL DEFAULT '',
    `source`       ENUM('manual','speedcam','phone') NOT NULL DEFAULT 'manual',
    `camera_id`    INT UNSIGNED NULL DEFAULT NULL,    -- se scatto autovelox DB
    `is_public`    TINYINT(1) NOT NULL DEFAULT 0,
    `deleted_at`   TIMESTAMP NULL DEFAULT NULL,       -- soft delete
    `created_at`   TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `updated_at`   TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
                       ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `idx_camy_photos_identifier_created` (`identifier`, `created_at`),
    KEY `idx_camy_photos_created` (`created_at`),
    KEY `idx_camy_photos_source` (`source`),
    KEY `idx_camy_photos_camera` (`camera_id`),
    CONSTRAINT `fk_camy_photos_camera` FOREIGN KEY (`camera_id`)
        REFERENCES `camy_cameras` (`id`) ON DELETE SET NULL ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Migrazione v1.0.0 -> v1.1.0 per installazioni esistenti (decommenta se
-- camy_photos esiste gia con il vecchio schema; il server fa lo stesso in
-- automatico se autoCreateTable = true):
-- ALTER TABLE `camy_photos`
--   ADD COLUMN `pos_x` DOUBLE NULL, ADD COLUMN `pos_y` DOUBLE NULL,
--   ADD COLUMN `pos_z` DOUBLE NULL, ADD COLUMN `rot_x` FLOAT NULL,
--   ADD COLUMN `rot_y` FLOAT NULL, ADD COLUMN `rot_z` FLOAT NULL,
--   ADD COLUMN `zone` VARCHAR(64) NOT NULL DEFAULT '',
--   ADD COLUMN `framed_type` VARCHAR(16) NOT NULL DEFAULT '',
--   ADD COLUMN `framed_model` VARCHAR(64) NOT NULL DEFAULT '',
--   ADD COLUMN `source` ENUM('manual','speedcam','phone') NOT NULL DEFAULT 'manual',
--   ADD COLUMN `camera_id` INT UNSIGNED NULL,
--   ADD COLUMN `is_public` TINYINT(1) NOT NULL DEFAULT 0,
--   ADD COLUMN `deleted_at` TIMESTAMP NULL,
--   ADD COLUMN `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
--       ON UPDATE CURRENT_TIMESTAMP;

-- ----------------------------------------------------------------------------
-- Violazioni autovelox
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `camy_speed_violations` (
    `id`             BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `camera_id`      INT UNSIGNED NULL DEFAULT NULL,  -- NULL = camera da config
    `camera_name`    VARCHAR(64) NOT NULL DEFAULT '', -- slug (anche cfg:*)
    `identifier`     VARCHAR(80) NOT NULL,
    `player_name`    VARCHAR(80) NOT NULL DEFAULT '',
    `plate`          VARCHAR(16) NOT NULL DEFAULT '',
    `vehicle_model`  VARCHAR(64) NOT NULL DEFAULT '',
    `vehicle_class`  TINYINT NULL DEFAULT NULL,
    `speed_kmh`      DECIMAL(6,1) NOT NULL,
    `limit_kmh`      SMALLINT UNSIGNED NOT NULL,
    `excess_kmh`     DECIMAL(6,1) GENERATED ALWAYS AS (`speed_kmh` - `limit_kmh`) STORED,
    `tolerance_kmh`  SMALLINT UNSIGNED NOT NULL DEFAULT 0,
    `zone`           VARCHAR(32) NOT NULL DEFAULT '',
    `street`         VARCHAR(160) NOT NULL DEFAULT '',
    `pos_x`          DOUBLE NULL DEFAULT NULL,
    `pos_y`          DOUBLE NULL DEFAULT NULL,
    `pos_z`          DOUBLE NULL DEFAULT NULL,
    `heading`        FLOAT NULL DEFAULT NULL,
    `photo_url`      VARCHAR(1024) NULL DEFAULT NULL,
    `photo_id`       BIGINT UNSIGNED NULL DEFAULT NULL,
    `fine_amount`    INT UNSIGNED NOT NULL DEFAULT 0, -- stimata (RP)
    `points`         TINYINT UNSIGNED NOT NULL DEFAULT 0,
    `status`         ENUM('pending','notified','paid','contested','dismissed')
                         NOT NULL DEFAULT 'notified',
    `notified_at`    TIMESTAMP NULL DEFAULT NULL,
    `created_at`     TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `updated_at`     TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
                         ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `idx_camy_viol_identifier_created` (`identifier`, `created_at`),
    KEY `idx_camy_viol_plate_created` (`plate`, `created_at`),
    KEY `idx_camy_viol_camera_created` (`camera_id`, `created_at`),
    KEY `idx_camy_viol_status_created` (`status`, `created_at`),
    KEY `idx_camy_viol_created` (`created_at`),
    CONSTRAINT `fk_camy_viol_camera` FOREIGN KEY (`camera_id`)
        REFERENCES `camy_cameras` (`id`) ON DELETE SET NULL ON UPDATE CASCADE,
    CONSTRAINT `fk_camy_viol_photo` FOREIGN KEY (`photo_id`)
        REFERENCES `camy_photos` (`id`) ON DELETE SET NULL ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- Preset camera sincronizzati (il KVP locale resta la copia offline)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `camy_presets` (
    `id`          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `identifier`  VARCHAR(80) NOT NULL,
    `name`        VARCHAR(64) NOT NULL,
    `pos_x`       DOUBLE NOT NULL,
    `pos_y`       DOUBLE NOT NULL,
    `pos_z`       DOUBLE NOT NULL,
    `rot_x`       FLOAT NOT NULL DEFAULT 0,
    `rot_y`       FLOAT NOT NULL DEFAULT 0,
    `rot_z`       FLOAT NOT NULL DEFAULT 0,
    `fov`         FLOAT NOT NULL DEFAULT 50,
    `mode`        VARCHAR(32) NOT NULL DEFAULT 'freecam',
    `is_public`   TINYINT(1) NOT NULL DEFAULT 0,
    `created_at`  TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `updated_at`  TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
                      ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uq_camy_presets_owner_name` (`identifier`, `name`),
    KEY `idx_camy_presets_public` (`is_public`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- Impostazioni chiave/valore JSON: globali (identifier='') o per giocatore
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `camy_settings` (
    `id`          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `scope`       ENUM('global','player') NOT NULL DEFAULT 'player',
    `identifier`  VARCHAR(80) NOT NULL DEFAULT '',    -- '' per scope=global
    `setting_key` VARCHAR(96) NOT NULL,
    `setting_value` JSON NULL,
    `created_at`  TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `updated_at`  TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
                      ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uq_camy_settings` (`scope`, `identifier`, `setting_key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- Audit log: azioni admin, violazioni, preset, foto eliminate...
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `camy_audit_log` (
    `id`               BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `actor_identifier` VARCHAR(80) NOT NULL DEFAULT '',
    `actor_name`       VARCHAR(80) NOT NULL DEFAULT '',
    `action`           VARCHAR(64) NOT NULL,  -- es. speedcam.add, violation.create
    `target_type`      VARCHAR(32) NOT NULL DEFAULT '',
    `target_id`        VARCHAR(64) NOT NULL DEFAULT '',
    `details`          JSON NULL,
    `created_at`       TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `idx_camy_audit_actor_created` (`actor_identifier`, `created_at`),
    KEY `idx_camy_audit_action_created` (`action`, `created_at`),
    KEY `idx_camy_audit_created` (`created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ============================================================================
-- Viste
-- ============================================================================
CREATE OR REPLACE VIEW `camy_recent_violations` AS
SELECT v.`id`, v.`camera_name`, c.`label` AS `camera_label`, v.`identifier`,
       v.`player_name`, v.`plate`, v.`vehicle_model`, v.`speed_kmh`,
       v.`limit_kmh`, v.`excess_kmh`, v.`zone`, v.`street`, v.`photo_url`,
       v.`fine_amount`, v.`points`, v.`status`, v.`created_at`
FROM `camy_speed_violations` v
LEFT JOIN `camy_cameras` c ON c.`id` = v.`camera_id`
WHERE v.`created_at` >= (NOW() - INTERVAL 30 DAY)
ORDER BY v.`created_at` DESC;

CREATE OR REPLACE VIEW `camy_violation_stats_by_camera` AS
SELECT v.`camera_name`,
       COUNT(*) AS `violations`,
       ROUND(AVG(v.`speed_kmh`), 1) AS `avg_speed_kmh`,
       MAX(v.`speed_kmh`) AS `max_speed_kmh`,
       ROUND(AVG(v.`excess_kmh`), 1) AS `avg_excess_kmh`,
       SUM(v.`fine_amount`) AS `total_fines`,
       MAX(v.`created_at`) AS `last_violation_at`
FROM `camy_speed_violations` v
GROUP BY v.`camera_name`
ORDER BY `violations` DESC;

CREATE OR REPLACE VIEW `camy_violation_stats_by_player` AS
SELECT v.`identifier`,
       MAX(v.`player_name`) AS `player_name`,
       COUNT(*) AS `violations`,
       MAX(v.`speed_kmh`) AS `max_speed_kmh`,
       SUM(v.`fine_amount`) AS `total_fines`,
       SUM(v.`points`) AS `total_points`,
       MAX(v.`created_at`) AS `last_violation_at`
FROM `camy_speed_violations` v
GROUP BY v.`identifier`
ORDER BY `violations` DESC;

CREATE OR REPLACE VIEW `camy_photo_stats` AS
SELECT p.`identifier`,
       MAX(p.`player_name`) AS `player_name`,
       COUNT(*) AS `photos`,
       SUM(p.`source` = 'speedcam') AS `speedcam_photos`,
       MAX(p.`created_at`) AS `last_photo_at`
FROM `camy_photos` p
WHERE p.`deleted_at` IS NULL
GROUP BY p.`identifier`
ORDER BY `photos` DESC;

-- ============================================================================
-- Seed: autovelox di esempio su DB (oltre a quelli in config.lua) e
-- impostazioni globali di default. INSERT IGNORE: rieseguibile senza danni.
-- ============================================================================
INSERT IGNORE INTO `camy_cameras`
    (`name`, `label`, `kind`, `pos_x`, `pos_y`, `pos_z`, `zone`, `speed_limit`, `radius`, `created_by`)
VALUES
    ('seed_la_puerta_fwy', 'La Puerta Freeway', 'speedcam', -750.0, -1400.0, 12.0, 'highway', NULL, 35.0, 'seed'),
    ('seed_senora_fwy',    'Senora Freeway',    'speedcam',  1400.0,  1200.0, 40.0, 'highway', NULL, 35.0, 'seed'),
    ('seed_downtown_ls',   'Downtown Los Santos','speedcam',   180.0,  -850.0, 32.0, 'urban',   NULL, 25.0, 'seed');

INSERT IGNORE INTO `camy_settings` (`scope`, `identifier`, `setting_key`, `setting_value`) VALUES
    ('global', '', 'speedcam.tolerance_kmh', JSON_OBJECT('value', 5)),
    ('global', '', 'speedcam.zone_limits', JSON_OBJECT('residential', 50, 'urban', 80, 'rural', 90, 'highway', 120)),
    ('global', '', 'phone.app_name', JSON_OBJECT('value', 'Camfy'));

-- ============================================================================
-- OPZIONALE (commentato): procedure ed eventi di manutenzione.
-- Richiedono privilegi EVENT/ROUTINE; abilita solo se sai cosa fai e
-- attiva l'event scheduler: SET GLOBAL event_scheduler = ON;
-- ============================================================================
-- DELIMITER //
-- CREATE PROCEDURE `camy_cleanup_old_data`(IN p_audit_days INT, IN p_deleted_photo_days INT)
-- BEGIN
--     DELETE FROM `camy_audit_log`
--      WHERE `created_at` < (NOW() - INTERVAL p_audit_days DAY);
--     DELETE FROM `camy_photos`
--      WHERE `deleted_at` IS NOT NULL
--        AND `deleted_at` < (NOW() - INTERVAL p_deleted_photo_days DAY);
-- END //
-- CREATE PROCEDURE `camy_player_summary`(IN p_identifier VARCHAR(80))
-- BEGIN
--     SELECT
--       (SELECT COUNT(*) FROM `camy_photos`
--         WHERE `identifier` = p_identifier AND `deleted_at` IS NULL) AS photos,
--       (SELECT COUNT(*) FROM `camy_speed_violations`
--         WHERE `identifier` = p_identifier) AS violations,
--       (SELECT COALESCE(SUM(`fine_amount`),0) FROM `camy_speed_violations`
--         WHERE `identifier` = p_identifier AND `status` IN ('pending','notified')) AS unpaid_fines,
--       (SELECT COUNT(*) FROM `camy_presets`
--         WHERE `identifier` = p_identifier) AS presets;
-- END //
-- DELIMITER ;
--
-- CREATE EVENT IF NOT EXISTS `camy_nightly_cleanup`
--   ON SCHEDULE EVERY 1 DAY STARTS (CURRENT_DATE + INTERVAL 1 DAY + INTERVAL 4 HOUR)
--   DO CALL `camy_cleanup_old_data`(180, 30);
