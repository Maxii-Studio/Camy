-- Camy - tabella foto
-- Importa questo file nel tuo database MySQL/MariaDB, oppure lascia
-- Config.Database.autoCreateTable = true e Camy la crea da sola.

CREATE TABLE IF NOT EXISTS `camy_photos` (
    `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
    `identifier` VARCHAR(80) NOT NULL,
    `player_name` VARCHAR(80) NOT NULL DEFAULT '',
    `image_url` VARCHAR(1024) NOT NULL,
    `coords` VARCHAR(128) NOT NULL DEFAULT '',
    `rotation` VARCHAR(128) NOT NULL DEFAULT '',
    `fov` FLOAT NOT NULL DEFAULT 50,
    `mode` VARCHAR(32) NOT NULL DEFAULT 'freecam',
    `street` VARCHAR(160) NOT NULL DEFAULT '',
    `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `idx_identifier` (`identifier`),
    KEY `idx_created_at` (`created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
