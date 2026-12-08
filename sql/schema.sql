-- ============================================================================
-- Nuke Nation Web - esquema (idempotente). Se ejecuta solo al iniciar la web.
-- Las tablas del juego (vip_users, lvl_base, sm_cookie*, nn_topweapon_*) son
-- creadas por los plugins; aca solo se crean si faltan, con el MISMO formato.
-- ============================================================================

-- Usuarios que iniciaron sesion con Steam en la web
CREATE TABLE IF NOT EXISTS `web_users` (
  `steamid64`     VARCHAR(20)  NOT NULL,
  `account_id`    INT UNSIGNED NOT NULL,
  `steam2`        VARCHAR(32)  NOT NULL DEFAULT '',  -- STEAM_0:Y:Z (formato del servidor)
  `persona_name`  VARCHAR(64)  NOT NULL DEFAULT '',
  `avatar`        VARCHAR(255) NOT NULL DEFAULT '',
  `profile_url`   VARCHAR(255) NOT NULL DEFAULT '',
  `country`       VARCHAR(4)   NULL,
  `created_at`    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `last_login`    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`steamid64`),
  UNIQUE KEY `uq_account` (`account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Ordenes de compra de VIP (1 orden = 1 mes)
CREATE TABLE IF NOT EXISTS `web_orders` (
  `id`                   INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `public_id`            CHAR(24)     NOT NULL,
  `steamid64`            VARCHAR(20)  NOT NULL,
  `account_id`           INT UNSIGNED NOT NULL,
  `steam2`               VARCHAR(32)  NOT NULL DEFAULT '',  -- STEAM_0:Y:Z
  `provider`             ENUM('mercadopago','paypal','manual') NOT NULL,
  `currency`             CHAR(3)      NOT NULL,
  `amount`               DECIMAL(10,2) NOT NULL,
  `vip_group`            VARCHAR(32)  NOT NULL,
  `days`                 INT UNSIGNED NOT NULL,
  `status`               ENUM('pending','approved','rejected','cancelled','expired') NOT NULL DEFAULT 'pending',
  `provider_ref`         VARCHAR(128) NULL,  -- preference_id (MP) / order id (PayPal)
  `provider_payment_id`  VARCHAR(128) NULL,  -- payment id (MP) / capture id (PayPal)
  `provider_status`      VARCHAR(64)  NULL,
  `payer_email`          VARCHAR(190) NULL,
  `checkout_url`         VARCHAR(1024) NULL,
  `vip_expires_after`    INT UNSIGNED NULL,  -- vencimiento resultante (unix) tras acreditar
  `created_at`           DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`           DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  `approved_at`          DATETIME     NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_public` (`public_id`),
  UNIQUE KEY `uq_provider_payment` (`provider`, `provider_payment_id`),
  KEY `idx_user_status` (`steamid64`, `status`),
  KEY `idx_provider_ref` (`provider_ref`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Historial de meses VIP acreditados (base de los niveles y medallas del perfil)
CREATE TABLE IF NOT EXISTS `web_vip_history` (
  `id`            INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `steamid64`     VARCHAR(20)  NOT NULL,
  `order_id`      INT UNSIGNED NULL,
  `vip_group`     VARCHAR(32)  NOT NULL,
  `days`          INT UNSIGNED NOT NULL,
  `source`        ENUM('purchase','admin','migration') NOT NULL DEFAULT 'purchase',
  `granted_by`    VARCHAR(20)  NULL,
  `expires_after` INT UNSIGNED NOT NULL,
  `created_at`    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_order` (`order_id`),
  KEY `idx_user` (`steamid64`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Registro de acciones (pagos, altas manuales, cambios de config)
CREATE TABLE IF NOT EXISTS `web_audit` (
  `id`         INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `actor`      VARCHAR(20)  NULL,
  `action`     VARCHAR(64)  NOT NULL,
  `details`    TEXT         NULL,
  `created_at` DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_action` (`action`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Noticias publicadas manualmente desde /admin (complementa a Discord)
CREATE TABLE IF NOT EXISTS `web_news` (
  `id`         INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `title`      VARCHAR(160) NOT NULL,
  `body`       TEXT         NOT NULL,
  `image_url`  VARCHAR(255) NULL,
  `author`     VARCHAR(64)  NOT NULL DEFAULT 'Staff',
  `created_at` DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Perfiles de Steam (nombre y foto) de todos los jugadores del ranking, cacheados desde la API de Steam
CREATE TABLE IF NOT EXISTS `web_steam_profiles` (
  `steamid64`    VARCHAR(20)  NOT NULL,
  `persona_name` VARCHAR(64)  NOT NULL DEFAULT '',
  `avatar`       VARCHAR(255) NOT NULL DEFAULT '',
  `profile_url`  VARCHAR(255) NOT NULL DEFAULT '',
  `country`      CHAR(2)      NULL,
  `updated_at`   DATETIME     NOT NULL,
  PRIMARY KEY (`steamid64`),
  KEY `idx_updated` (`updated_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------
-- Tablas del juego (formato identico al que crean los plugins)
-- ---------------------------------------------------------------------------

-- sistemavipmysql.sp (vip_core)
CREATE TABLE IF NOT EXISTS `vip_users` (
  `account_id` INT UNSIGNED NOT NULL,
  `name`       VARCHAR(64)  NOT NULL DEFAULT 'unknown',
  `lastvisit`  INT UNSIGNED NOT NULL DEFAULT 0,
  `vip_group`  VARCHAR(64)  NOT NULL,
  `expires`    INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`account_id`)
) DEFAULT CHARSET=utf8mb4;

-- SourceMod clientprefs (requiere "clientprefs" apuntando a MySQL en databases.cfg)
CREATE TABLE IF NOT EXISTS `sm_cookies` (
  `id`          INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `name`        VARCHAR(30)  NOT NULL UNIQUE,
  `description` VARCHAR(255),
  `access`      INT,
  PRIMARY KEY (`id`)
);

CREATE TABLE IF NOT EXISTS `sm_cookie_cache` (
  `player`    VARCHAR(65) NOT NULL,
  `cookie_id` INT(10)     NOT NULL,
  `value`     VARCHAR(100),
  `timestamp` INT         NOT NULL,
  PRIMARY KEY (`player`, `cookie_id`)
);

-- topweapon.sp
CREATE TABLE IF NOT EXISTS `nn_topweapon_kills` (
  `steamid` VARCHAR(32) NOT NULL,
  `name` VARCHAR(64) NOT NULL,
  `weapon` VARCHAR(32) NOT NULL,
  `kills` INT(11) UNSIGNED NOT NULL DEFAULT 0,
  `last_updated` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`steamid`, `weapon`),
  INDEX `idx_weapon_kills` (`weapon`, `kills` DESC)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `nn_topweapon_aces` (
  `steamid` VARCHAR(32) NOT NULL,
  `name` VARCHAR(64) NOT NULL,
  `aces` INT(11) UNSIGNED NOT NULL DEFAULT 0,
  `last_updated` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`steamid`),
  INDEX `idx_aces` (`aces` DESC)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Estados de los módulos VIP compartidos con el juego (plugin nn_vip_estados.smx)
CREATE TABLE IF NOT EXISTS nn_vip_prefs (
  steamid VARCHAR(32) NOT NULL,
  name VARCHAR(40) NOT NULL,
  value VARCHAR(128) NOT NULL DEFAULT '',
  updated INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (steamid, name),
  KEY idx_updated (updated)
) DEFAULT CHARSET=utf8mb4;

-- Ventas por transferencia cargadas a mano desde /admin, con el comprobante adjunto.
-- El archivo va en la base (Render borra el disco en cada deploy). Máximo 5 MB.
CREATE TABLE IF NOT EXISTS `web_transfers` (
  `id`            INT UNSIGNED  NOT NULL AUTO_INCREMENT,
  `steamid64`     VARCHAR(20)   NULL,
  `buyer`         VARCHAR(80)   NOT NULL DEFAULT '',
  `amount`        DECIMAL(10,2) NOT NULL,
  `currency`      CHAR(3)       NOT NULL DEFAULT 'ARS',
  `vip_group`     VARCHAR(32)   NULL,
  `days`          INT UNSIGNED  NULL,
  `paid_on`       DATE          NOT NULL,
  `note`          VARCHAR(500)  NOT NULL DEFAULT '',
  `receipt`       MEDIUMBLOB    NULL,
  `receipt_mime`  VARCHAR(40)   NULL,
  `receipt_name`  VARCHAR(120)  NULL,
  `vip_granted`   TINYINT(1)    NOT NULL DEFAULT 0,
  `created_by`    VARCHAR(20)   NOT NULL,
  `created_at`    DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_paid` (`paid_on`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
