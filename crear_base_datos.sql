-- =====================================================================
-- PROYECTO:    Diseño y validación de una arquitectura computacional
--              basada en analítica de datos y Process Mining para la
--              optimización de procesos en ECAAAS ESP - Saravena
-- PROCESO:     330 - Solicitud de cambio de medidor
-- ARCHIVO:     crear_base_datos.sql
-- AUTOR:       Diego S. Morales Vera
-- FECHA:       Junio de 2026
-- MOTOR:       MySQL (XAMPP - phpMyAdmin)
-- ---------------------------------------------------------------------
-- DESCRIPCIÓN: Define el esquema completo de la base de datos analítica.
--              Crea las 8 tablas del modelo relacional (dimensiones,
--              hechos, auditoría e hipótesis) y las 7 vistas que
--              preparan el Event Log en formato XES y los insumos de
--              los KPIs. Es la primera parte del desarrollo del proyecto.
-- ENTRADAS:    Ninguna (Creación de estructura DB).
-- SALIDAS:     Base de datos 'ecaaas_process_mining' con 8 tablas,
--              7 vistas y el catálogo de 18 actividades cargado.
-- =====================================================================

CREATE DATABASE IF NOT EXISTS ecaaas_process_mining
    CHARACTER SET utf8mb4
    COLLATE utf8mb4_spanish_ci;
 
USE ecaaas_process_mining;


-- TABLA 1: USUARIO
-- Dimensión: suscriptores del servicio asociados a cada orden de trabajo.
CREATE TABLE IF NOT EXISTS usuario (
    codigo_usuario  VARCHAR(20)  NOT NULL,
    direccion       VARCHAR(200),
    ruta_lectura    VARCHAR(50),
    barrio          VARCHAR(100),
    municipio       VARCHAR(100) DEFAULT 'Saravena',
    PRIMARY KEY (codigo_usuario)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;


-- TABLA 2: CUADRILLA
-- Dimensión: equipos operativos que ejecutan los cambios en campo.
-- FIX-01: zona_geografica permite NULL — no se inventan zonas sin
-- catálogo oficial. El ETL las carga desde cuadrillas_zonas.csv.
CREATE TABLE IF NOT EXISTS cuadrilla (
    codigo_cuadrilla  VARCHAR(10)  NOT NULL,
    zona_geografica   VARCHAR(100) DEFAULT NULL   COMMENT 'NULL si no hay catálogo oficial de zonas',
    descripcion       VARCHAR(200),
    PRIMARY KEY (codigo_cuadrilla)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;


-- TABLA 3: MEDIDOR
-- Dimensión: medidores instalados o retirados en cada orden de trabajo.
CREATE TABLE IF NOT EXISTS medidor (
    numero_medidor       VARCHAR(50)  NOT NULL,
    marca                VARCHAR(50),
    anio_fabricacion     SMALLINT,
    modelo               VARCHAR(100),
    lectura_final        INT          DEFAULT 0,
    tipo_evento_medidor  ENUM('retirado', 'instalado') DEFAULT 'instalado',
    PRIMARY KEY (numero_medidor)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- TABLA 4: ACTIVIDAD
-- Catálogo de 18 actividades del proceso 330 con relevancia analítica
-- (actividades con timestamp potencial para el Event Log).
-- Este número NO es el total de elementos del diagrama BPMN, sino
-- exclusivamente las actividades/tareas catalogadas para Process Mining.
--
-- Cobertura AS-IS:  4 actividades derivables de ARCOSIS (A01-A04)
--                   → 4/18 = 22.2% del proceso cubierto actualmente
-- Cobertura TO-BE: 14 actividades pendientes de captura digital (B01-B14)
--                   → 77.8% requiere app móvil / formulario digital
CREATE TABLE IF NOT EXISTS actividad (
    activity_id         VARCHAR(5)   NOT NULL,
    nombre_actividad    VARCHAR(150) NOT NULL,
    fase_proceso        ENUM('Apertura','Ejecucion','Cierre','Notificacion','Pago') NOT NULL,
    pool_responsable    ENUM('ECAAAS','Fontanero','Usuario') NOT NULL DEFAULT 'ECAAAS',
    derivable_arcosis   TINYINT(1)   NOT NULL DEFAULT 0
                        COMMENT '1=disponible en ARCOSIS hoy, 0=requiere captura digital TO-BE',
    descripcion         VARCHAR(400),
    PRIMARY KEY (activity_id),
    UNIQUE KEY uq_nombre (nombre_actividad(100))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- TABLA 5: CASO
-- Hechos: una fila por orden de trabajo (el "case" del Event Log).
CREATE TABLE IF NOT EXISTS caso (
    case_id           VARCHAR(30)  NOT NULL,
    numero_ot         VARCHAR(20)  NOT NULL,
    codigo_usuario    VARCHAR(20),
    codigo_cuadrilla  VARCHAR(10),
    causal_arcosis    VARCHAR(150),
    fecha_proceso     DATE,
    caso_completo     TINYINT(1)   DEFAULT 0,
    PRIMARY KEY (case_id),
    UNIQUE KEY uq_ot (numero_ot),
    KEY idx_fecha     (fecha_proceso),
    KEY idx_causal    (causal_arcosis(50)),
    KEY idx_cuadrilla (codigo_cuadrilla),
    FOREIGN KEY (codigo_usuario)   REFERENCES usuario(codigo_usuario)     ON DELETE SET NULL,
    FOREIGN KEY (codigo_cuadrilla) REFERENCES cuadrilla(codigo_cuadrilla) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;


-- TABLA 6: EVENTO
-- Hechos: tabla central del Event Log. Cada fila es la ocurrencia de
-- una actividad dentro de una orden de trabajo.
--
-- FIX-02: columna sequence_order añadida.
-- PROBLEMA RAÍZ: ARCOSIS (Crystal Reports) solo registra la FECHA del
-- proceso, no la hora de cada actividad. Todos los eventos de una
-- misma OT comparten timestamp_evt. Sin sequence_order, el
-- ORDER BY timestamp_evt en las consultas de variantes es NO DETERMINISTA
-- (el motor puede devolver los eventos en cualquier orden).
--
-- SOLUCIÓN: sequence_order asigna la posición real observada en el XLS
-- (la sección de instalación se imprime antes que la de retiro):
--   1 = A01 (OT registrada en ARCOSIS)
--   2 = A03 (Instalación del medidor nuevo)
--   3 = A02 (Retiro del medidor antiguo)
--   4 = A04 (Cierre de la OT)
-- Así, ORDER BY case_id, sequence_order es siempre correcto.
CREATE TABLE IF NOT EXISTS evento (
    event_id        BIGINT       NOT NULL AUTO_INCREMENT,
    case_id         VARCHAR(30)  NOT NULL,
    activity_id     VARCHAR(5)   NOT NULL,
    numero_medidor  VARCHAR(50),
    timestamp_evt   DATETIME     NOT NULL,
    sequence_order  TINYINT      NOT NULL DEFAULT 1
                    COMMENT 'Posición en el caso: 1=apertura,2=instalacion,3=retiro,4=cierre',
    lifecycle       ENUM('start','complete') DEFAULT 'complete',
    fuente_dato     ENUM('arcosis_informe','captura_digital_futura','manual')
                    NOT NULL DEFAULT 'arcosis_informe',
    confiabilidad   ENUM('alta','media','baja') DEFAULT 'alta',
    observaciones   TEXT,
    PRIMARY KEY (event_id),
    KEY idx_case         (case_id),
    KEY idx_timestamp    (timestamp_evt),
    KEY idx_activity     (activity_id),
    KEY idx_case_seq     (case_id, sequence_order),   -- índice principal para variantes
    KEY idx_case_ts      (case_id, timestamp_evt),
    FOREIGN KEY (case_id)        REFERENCES caso(case_id)          ON DELETE CASCADE,
    FOREIGN KEY (activity_id)    REFERENCES actividad(activity_id)  ON DELETE RESTRICT,
    FOREIGN KEY (numero_medidor) REFERENCES medidor(numero_medidor)  ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;


-- TABLA 7: DATA_QUALITY_LOG — GOBERNANZA DE DATOS (FIX-04)
-- Registra metadatos de cada ejecución del ETL para trazabilidad.
-- El hash MD5 del archivo fuente permite detectar si se carga el
-- mismo archivo dos veces o si el informe cambió entre ejecuciones.
-- Cumple con el principio de trazabilidad de la gobernanza de datos.
-- ─────────────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS data_quality_log (
    log_id             BIGINT AUTO_INCREMENT PRIMARY KEY,
    ts_carga           DATETIME     NOT NULL,
    archivo_fuente     VARCHAR(255),
    md5_archivo        VARCHAR(32)  COMMENT 'Hash MD5 del XLS fuente para detectar duplicados',
    filas_fuente       INT          COMMENT 'Filas totales en el XLS antes de filtrar',
    registros_validos  INT          COMMENT 'Registros con OT y fecha válidos',
    descartados        INT          COMMENT 'Filas descartadas (sin OT o sin fecha)',
    completitud_pct    DECIMAL(5,2) COMMENT '% registros válidos / fuente — KPI de calidad',
    casos_generados    INT,
    eventos_generados  INT,
    observaciones      TEXT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- TABLA 8: HIPOTESIS_RESULTADO — ESTADÍSTICA INFERENCIAL
-- Registra formalmente las hipótesis del proyecto y sus resultados
-- estadísticos. Esto convierte el análisis descriptivo en inferencial,
-- un requisito académico importante para un trabajo de grado.
-- Los campos de resultado los actualiza process_mining_estadistica.py.
CREATE TABLE IF NOT EXISTS hipotesis_resultado (
    hipotesis_id       VARCHAR(10)  NOT NULL,
    descripcion_h0     VARCHAR(500) NOT NULL COMMENT 'Hipótesis nula (H0)',
    descripcion_h1     VARCHAR(500) NOT NULL COMMENT 'Hipótesis alternativa (H1)',
    prueba_estadistica VARCHAR(100) COMMENT 'Ej: Chi-cuadrado, Kruskal-Wallis, Z de proporción',
    nivel_significancia DECIMAL(4,3) DEFAULT 0.050 COMMENT 'alfa — típicamente 0.05',
    valor_p            DECIMAL(10,6) COMMENT 'p-value calculado',
    estadistico        DECIMAL(12,4) COMMENT 'Valor del estadístico de prueba',
    gl_n               VARCHAR(50)  COMMENT 'Grados de libertad o n muestral',
    decision           ENUM('Rechazar H0','No rechazar H0','Inconcluso') DEFAULT 'Inconcluso',
    interpretacion     TEXT         COMMENT 'Significado operativo del resultado',
    fecha_calculo      DATE,
    PRIMARY KEY (hipotesis_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- DATOS INICIALES — Catálogo de actividades BOPMN

-- 4 actividades derivables de ARCOSIS (cobertura ACTUAL: 22.2%)
INSERT INTO actividad VALUES
('A01','OT registrada en Arcosis',       'Apertura',      'ECAAAS',    1, 'El sistema Arcosis abre la OT con causal asignada. Timestamp confiable.'),
('A02','Retiro del medidor antiguo',      'Ejecucion',     'Fontanero', 1, 'Fontanero desinstala el medidor existente. Fecha derivada del informe.'),
('A03','Instalacion del medidor nuevo',   'Ejecucion',     'Fontanero', 1, 'Se instala el nuevo medidor con garantia de 12 meses.'),
('A04','Cierre de la OT en Arcosis',      'Cierre',        'ECAAAS',    1, 'Arcosis registra estado final: completado y solucionado.');

-- 14 actividades objetivo TO-BE (requieren captura digital)
INSERT INTO actividad VALUES
('B01','Deteccion de necesidad de cambio','Apertura',      'ECAAAS',    0, 'TO-BE: Proceso 305 o consumo-cero desencadena el proceso 330.'),
('B02','Notificacion al usuario',         'Notificacion',  'ECAAAS',    0, 'TO-BE: Empresa notifica al usuario con plazo de 30 días (Ley 142/1994).'),
('B03','Respuesta del usuario',           'Notificacion',  'Usuario',   0, 'TO-BE: Usuario acepta o rechaza el cambio dentro del plazo.'),
('B04','Seleccion modalidad de pago',     'Pago',          'Usuario',   0, 'TO-BE: Usuario elige contado, factura o cuotas diferidas.'),
('B05','Registro del pago contado',       'Pago',          'ECAAAS',    0, 'TO-BE: Pago inmediato $230.600 + $2.667 sello registrado.'),
('B06','Registro pago por factura',       'Pago',          'ECAAAS',    0, 'TO-BE: Factura de venta independiente del recibo de servicios.'),
('B07','Registro pago diferido en recibo','Pago',          'ECAAAS',    0, 'TO-BE: Cuotas diferidas cargadas al recibo mensual del usuario.'),
('B08','Envio orden al fontanero',        'Ejecucion',     'ECAAAS',    0, 'TO-BE: Orden de campo enviada con timestamp digital al fontanero.'),
('B09','Llegada al domicilio',            'Ejecucion',     'Fontanero', 0, 'TO-BE: Timestamp de llegada al domicilio capturado en app móvil.'),
('B10','Inspeccion del medidor en campo', 'Ejecucion',     'Fontanero', 0, 'TO-BE: Resultado de inspección registrado digitalmente.'),
('B11','Verificacion garantia 12 meses',  'Ejecucion',     'Fontanero', 0, 'TO-BE: Confirmación de garantía del medidor instalado.'),
('B12','Reporte de campo al sistema',     'Ejecucion',     'Fontanero', 0, 'TO-BE: Fontanero reporta resultado desde app; sincronización con Arcosis.'),
('B13','Carga de cuotas al sistema',      'Pago',          'ECAAAS',    0, 'TO-BE: Si pago diferido, cuotas registradas automáticamente.'),
('B14','Notificacion de cierre al usuario','Cierre',       'ECAAAS',    0, 'TO-BE: Confirmación digital al usuario del cambio ejecutado.');

-- HIPÓTESIS ESTADÍSTICAS DEL PROYECTO (planteamiento formal)
-- Los resultados (estadístico, p-valor, decisión) se calculan y
-- actualizan posteriormente con process_mining_estadistica.py.
INSERT INTO hipotesis_resultado
  (hipotesis_id, descripcion_h0, descripcion_h1,
   prueba_estadistica, nivel_significancia, fecha_calculo) VALUES
 
('H1',
 'La distribución de OTs por causal es uniforme (proporciones iguales entre causales)',
 'La distribución de OTs por causal NO es uniforme — existe una causal dominante',
 'Chi-cuadrado de bondad de ajuste', 0.050, CURDATE()),
 
('H2',
 'La productividad (OTs/día) es igual entre todas las cuadrillas',
 'Existe al menos una cuadrilla con productividad significativamente diferente',
 'Kruskal-Wallis (no paramétrico, dado n pequeño por cuadrilla)', 0.050, CURDATE()),
 
('H3',
 'La tasa de casos completos (retiro+instalación) es menor o igual al 95%',
 'La tasa de casos completos supera significativamente el 95%',
 'Prueba Z de proporción (unilateral derecha)', 0.050, CURDATE()),
 
('H4',
 'La antigüedad promedio de medidores retirados NO difiere entre marcas',
 'La antigüedad promedio de medidores retirados difiere significativamente entre marcas',
 'Kruskal-Wallis (no paramétrico)', 0.050, CURDATE()),
 
('H5',
 'La caída de febrero 2026 (-97.5%) es ruido aleatorio y no una anomalía real',
 'La caída de febrero 2026 es una anomalía estadísticamente significativa (outlier 3-sigma)',
 'Z-score / carta de control (3-sigma) sobre serie mensual de OTs', 0.050, CURDATE());


-- VISTAS ANALÍTICAS (con sequence_order — FIX-02)
 
-- Vista 1: Event Log para PM4Py — formato XES, ordenado por sequence_order
CREATE OR REPLACE VIEW v_event_log AS
SELECT
    e.case_id                          AS `case:concept:name`,
    a.nombre_actividad                 AS `concept:name`,
    e.timestamp_evt                    AS `time:timestamp`,
    e.sequence_order                   AS `sequence:order`,
    c.codigo_cuadrilla                 AS `org:resource`,
    e.lifecycle                        AS `lifecycle:transition`,
    c.causal_arcosis,
    m.marca                            AS marca_medidor,
    m.anio_fabricacion,
    -- FIX-03: antigüedad calculada dinámicamente (no hardcodeada)
    CASE WHEN m.anio_fabricacion IS NOT NULL
         THEN YEAR(CURDATE()) - m.anio_fabricacion
         ELSE NULL END                 AS anios_uso_medidor,
    e.fuente_dato
FROM evento e
JOIN caso c        ON e.case_id      = c.case_id
JOIN actividad a   ON e.activity_id  = a.activity_id
LEFT JOIN medidor m ON e.numero_medidor = m.numero_medidor
-- FIX-02: ORDER BY determinista usando sequence_order
ORDER BY e.case_id, e.sequence_order, e.timestamp_evt;
 
-- Vista 2: Resumen de casos por causal
CREATE OR REPLACE VIEW v_resumen_causal AS
SELECT
    causal_arcosis,
    COUNT(DISTINCT case_id)                                   AS total_casos,
    ROUND(COUNT(DISTINCT case_id) * 100.0 / (SELECT COUNT(*) FROM caso), 2) AS porcentaje
FROM caso
GROUP BY causal_arcosis
ORDER BY total_casos DESC;

-- Vista 3: Productividad por cuadrilla
-- Vista 3: Productividad por cuadrilla
CREATE OR REPLACE VIEW v_productividad_cuadrilla AS
SELECT
    c.codigo_cuadrilla,
    COUNT(DISTINCT c.case_id)       AS ots_ejecutadas,
    MIN(c.fecha_proceso)            AS primera_ot,
    MAX(c.fecha_proceso)            AS ultima_ot,
    COUNT(DISTINCT c.fecha_proceso) AS dias_activos,
    ROUND(COUNT(DISTINCT c.case_id) / NULLIF(COUNT(DISTINCT c.fecha_proceso), 0), 2)
                                    AS ots_por_dia
FROM caso c
GROUP BY c.codigo_cuadrilla
ORDER BY ots_ejecutadas DESC;

-- Vista 4: Distribución temporal mensual
CREATE OR REPLACE VIEW v_distribucion_temporal AS
SELECT
    DATE_FORMAT(fecha_proceso, '%Y-%m')    AS mes,
    COUNT(DISTINCT case_id)                AS total_ots,
    COUNT(DISTINCT codigo_cuadrilla)       AS cuadrillas_activas,
    COUNT(DISTINCT causal_arcosis)         AS tipos_causal_distintos
FROM caso
GROUP BY DATE_FORMAT(fecha_proceso, '%Y-%m')
ORDER BY mes;
 
-- Vista 5: Volumen semanal
CREATE OR REPLACE VIEW v_volumen_semanal AS
SELECT
    YEARWEEK(fecha_proceso, 1)             AS semana_iso,
    MIN(fecha_proceso)                     AS inicio_semana,
    COUNT(DISTINCT case_id)                AS ots_semana,
    COUNT(DISTINCT codigo_cuadrilla)       AS cuadrillas_activas
FROM caso
GROUP BY YEARWEEK(fecha_proceso, 1)
ORDER BY semana_iso;

-- Vista 6: Cobertura de actividades BPMN
-- Muestra cuántas de las 18 actividades definidas tienen eventos reales
-- (AS-IS) frente a cuáles son objetivo TO-BE. Es la base del KPI-09.
CREATE OR REPLACE VIEW v_cobertura_bpmn AS
SELECT
    a.activity_id,
    a.nombre_actividad,
    a.pool_responsable,
    a.derivable_arcosis,
    COUNT(e.event_id)  AS eventos_en_log,
    CASE WHEN a.derivable_arcosis = 1 AND COUNT(e.event_id) > 0
         THEN 'Cubierto (AS-IS)'
         WHEN a.derivable_arcosis = 0
         THEN 'Pendiente (TO-BE)'
         ELSE 'Sin datos — revisar'
    END                AS estado_cobertura
FROM actividad a
LEFT JOIN evento e ON a.activity_id = e.activity_id
GROUP BY a.activity_id, a.nombre_actividad, a.pool_responsable, a.derivable_arcosis
ORDER BY a.derivable_arcosis DESC, a.activity_id;
 
-- Vista 7: Resumen de gobernanza (historial de cargas ETL)
CREATE OR REPLACE VIEW v_gobernanza_resumen AS
SELECT
    ts_carga,
    archivo_fuente,
    md5_archivo,
    filas_fuente,
    registros_validos,
    descartados,
    completitud_pct,
    casos_generados,
    eventos_generados
FROM data_quality_log
ORDER BY ts_carga DESC;

-- VERIFICACIÓN FINAL DE LA CREACIÓN DEL ESQUEMA
SELECT 'Base de datos creada correctamente' AS resultado;
SELECT TABLE_NAME AS tabla
FROM information_schema.TABLES
WHERE TABLE_SCHEMA = 'ecaaas_process_mining'
ORDER BY TABLE_NAME;
