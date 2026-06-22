-- =====================================================================
-- PROYECTO:    Diseño y validación de una arquitectura computacional
--              basada en analítica de datos y Process Mining para la
--              optimización de procesos en ECAAAS ESP - Saravena
-- PROCESO:     330 - Solicitud de cambio de medidor
-- ARCHIVO:     kpis_sql.sql
-- AUTOR:       Diego S. Morales Vera
-- FECHA:       Junio de 2026
-- MOTOR:       MySQL (XAMPP - phpMyAdmin)
-- ---------------------------------------------------------------------
-- DESCRIPCIÓN: Calcula los 10 KPIs operativos del proceso 330, los
--              insumos de las pruebas estadísticas (H1-H5), las
--              actualizaciones de la tabla hipotesis_resultado y el
--              tablero de gobernanza de datos. Es la fuente de los
--              indicadores que consume el dashboard de Power BI.
-- ENTRADAS:    Tablas y vistas creadas por crear_base_datos.sql, ya
--              pobladas por datos_generados.sql.
-- SALIDAS:     Conjuntos de resultados (KPIs e insumos) y actualización
--              de la tabla hipotesis_resultado.
-- =====================================================================

USE ecaaas_process_mining;
 
-- ─────────────────────────────────────────────────────────────────────
-- KPI-01: TASA DE EJECUCIÓN MENSUAL
-- ─────────────────────────────────────────────────────────────────────
SELECT
    DATE_FORMAT(fecha_proceso, '%Y-%m')  AS mes,
    COUNT(DISTINCT case_id)              AS ots_ejecutadas,
    COUNT(DISTINCT codigo_cuadrilla)     AS cuadrillas_activas
FROM caso
GROUP BY DATE_FORMAT(fecha_proceso, '%Y-%m')
ORDER BY mes;

-- ─────────────────────────────────────────────────────────────────────
-- KPI-02: PRODUCTIVIDAD POR CUADRILLA
-- ─────────────────────────────────────────────────────────────────────
SELECT * FROM v_productividad_cuadrilla;
 
-- ─────────────────────────────────────────────────────────────────────
-- KPI-03: COBERTURA DE CUADRILLAS ACTIVAS POR MES
-- ─────────────────────────────────────────────────────────────────────
SELECT * FROM v_distribucion_temporal;
 
-- ─────────────────────────────────────────────────────────────────────
-- KPI-04: VARIACIÓN MENSUAL DE VOLUMEN (función LAG)
-- Detecta la caída de febrero 2026: de 161 a 4 OTs = -97.5%
-- ─────────────────────────────────────────────────────────────────────
SELECT
    mes_actual,
    ots_mes_actual,
    ots_mes_anterior,
    CASE
        WHEN ots_mes_anterior IS NULL OR ots_mes_anterior = 0 THEN NULL
        ELSE ROUND((ots_mes_actual - ots_mes_anterior) * 100.0 / ots_mes_anterior, 1)
    END AS variacion_porcentual,
    CASE
        WHEN ots_mes_anterior IS NULL THEN 'Primer mes'
        WHEN ABS((ots_mes_actual - ots_mes_anterior) * 100.0 / ots_mes_anterior) > 40
             THEN 'ALERTA: variacion > +/-40%'
        ELSE 'Normal'
    END AS semaforo
FROM (
    SELECT
        DATE_FORMAT(fecha_proceso, '%Y-%m')                       AS mes_actual,
        COUNT(DISTINCT case_id)                                   AS ots_mes_actual,
        LAG(COUNT(DISTINCT case_id)) OVER (ORDER BY DATE_FORMAT(fecha_proceso, '%Y-%m'))
                                                                  AS ots_mes_anterior
    FROM caso
    GROUP BY DATE_FORMAT(fecha_proceso, '%Y-%m')
) sub
ORDER BY mes_actual;

-- ─────────────────────────────────────────────────────────────────────
-- KPI-05: ÍNDICE DE CAMBIOS PROGRAMADOS VS CORRECTIVOS
-- ─────────────────────────────────────────────────────────────────────
SELECT
    CASE
        WHEN causal_arcosis LIKE '%VIDA UTIL%' THEN 'Programado (fin vida útil)'
        WHEN causal_arcosis LIKE '%DEFECTUOSO%' THEN 'Correctivo (defectuoso)'
        WHEN causal_arcosis LIKE '%SOLICITUD%'  THEN 'A solicitud del usuario'
        WHEN causal_arcosis LIKE '%CCU%'        THEN 'Incumplimiento CCU'
        ELSE 'Otro / Sin causal'
    END                                                              AS tipo_intervencion,
    COUNT(DISTINCT case_id)                                          AS total_casos,
    ROUND(COUNT(DISTINCT case_id) * 100.0 / (SELECT COUNT(*) FROM caso), 2) AS porcentaje
FROM caso
GROUP BY tipo_intervencion
ORDER BY total_casos DESC;
 
-- ─────────────────────────────────────────────────────────────────────
-- KPI-06: TASA DE CASOS COMPLETOS
-- ─────────────────────────────────────────────────────────────────────
SELECT
    CASE caso_completo WHEN 1 THEN 'Completo (retiro + instalacion)'
                       ELSE     'Incompleto (solo un evento)' END AS estado,
    COUNT(*)                                                       AS total,
    ROUND(COUNT(*) * 100.0 / (SELECT COUNT(*) FROM caso), 2)      AS porcentaje
FROM caso
GROUP BY caso_completo;
 
-- ─────────────────────────────────────────────────────────────────────
-- KPI-07: DISTRIBUCIÓN POR MARCA DE MEDIDOR
-- ─────────────────────────────────────────────────────────────────────
SELECT
    COALESCE(marca, 'Sin registro')        AS marca,
    COUNT(*)                               AS medidores,
    ROUND(COUNT(*) * 100.0 / (SELECT COUNT(*) FROM medidor), 2) AS porcentaje
FROM medidor
GROUP BY marca
ORDER BY medidores DESC;

-- ─────────────────────────────────────────────────────────────────────
-- KPI-08: ANTIGÜEDAD PROMEDIO DE MEDIDORES REEMPLAZADOS
-- FIX-03: YEAR(CURDATE()) sustituye el año hardcodeado, de modo que el
-- cálculo es siempre correcto independientemente del año de ejecución.
-- ─────────────────────────────────────────────────────────────────────
SELECT
    ROUND(AVG(YEAR(CURDATE()) - anio_fabricacion), 1)  AS anios_promedio,
    MIN(YEAR(CURDATE()) - anio_fabricacion)            AS min_anios,
    MAX(YEAR(CURDATE()) - anio_fabricacion)            AS max_anios,
    ROUND(STDDEV(YEAR(CURDATE()) - anio_fabricacion), 2) AS desv_estandar,
    COUNT(*)                                           AS medidores_con_dato
FROM medidor
WHERE anio_fabricacion IS NOT NULL
  AND tipo_evento_medidor = 'retirado';
 
-- Distribución por año de fabricación (FIX-03)
SELECT
    anio_fabricacion,
    COUNT(*)                               AS cantidad,
    (YEAR(CURDATE()) - anio_fabricacion)   AS anios_de_uso
FROM medidor
WHERE anio_fabricacion IS NOT NULL
GROUP BY anio_fabricacion
ORDER BY anio_fabricacion;

-- ─────────────────────────────────────────────────────────────────────
-- KPI-09: COBERTURA DE EVENTOS DEL BPMN
-- El catálogo formal define 18 actividades, de las cuales 4 son
-- derivables de ARCOSIS hoy (AS-IS, 22.2%) y 14 son objetivo TO-BE.
-- ─────────────────────────────────────────────────────────────────────
SELECT * FROM v_cobertura_bpmn;
 
-- Resumen ejecutivo de cobertura
SELECT
    SUM(derivable_arcosis)                  AS eventos_AS_IS,
    SUM(1 - derivable_arcosis)              AS eventos_TO_BE,
    COUNT(*)                                AS total_bpmn,
    ROUND(SUM(derivable_arcosis) * 100.0 / COUNT(*), 1) AS cobertura_actual_pct,
    ROUND(SUM(1 - derivable_arcosis) * 100.0 / COUNT(*), 1) AS brecha_digital_pct
FROM actividad;
 
-- ─────────────────────────────────────────────────────────────────────
-- KPI-10: VARIANTES DEL PROCESO — FIX-02: usa sequence_order
-- ─────────────────────────────────────────────────────────────────────
SELECT
    GROUP_CONCAT(activity_id ORDER BY sequence_order, timestamp_evt SEPARATOR ' → ') AS secuencia,
    COUNT(*)                                                           AS frecuencia,
    ROUND(COUNT(*) * 100.0 / (SELECT COUNT(DISTINCT case_id) FROM evento), 2) AS porcentaje
FROM evento
GROUP BY case_id
ORDER BY frecuencia DESC
LIMIT 10;


-- =====================================================================
-- SECCIÓN D — ESTADÍSTICA INFERENCIAL: INSUMOS DE LAS PRUEBAS
-- Estas consultas calculan los estadísticos de apoyo de las pruebas
-- formales definidas en la tabla hipotesis_resultado. Se interpretan
-- con un nivel de significancia α = 0.05.
-- =====================================================================
 
-- ─────────────────────────────────────────────────────────────────────
-- H1: Chi-cuadrado — ¿La distribución por causal es uniforme?
-- H0: Todas las causales tienen la misma frecuencia esperada
-- H1: Existe al menos una causal significativamente más frecuente
--
-- Procedimiento manual de Chi-cuadrado:
--   chi2 = SUMA [(Oi - Ei)^2 / Ei]
--   Ei   = N_total / k  (frecuencia esperada bajo distribución uniforme)
-- Se trabaja con 3 categorías (Programado, Correctivo, Otro), por lo que
-- gl = k - 1 = 2 y el valor crítico al 95% es 5.991.
-- ─────────────────────────────────────────────────────────────────────
SELECT
    'H1 — Datos para Chi-cuadrado de causales' AS prueba,
    causal_agrupada,
    oi,
    total_n,
    k_categorias,
    ROUND(total_n / k_categorias, 2)          AS ei_esperado,
    ROUND(POW(oi - total_n / k_categorias, 2)
          / (total_n / k_categorias), 4)      AS componente_chi2
FROM (
    SELECT
        CASE
            WHEN causal_arcosis LIKE '%VIDA UTIL%'  THEN 'Programado'
            WHEN causal_arcosis LIKE '%DEFECTUOSO%' THEN 'Correctivo'
            ELSE 'Otro'
        END                              AS causal_agrupada,
        COUNT(DISTINCT case_id)          AS oi,
        (SELECT COUNT(*) FROM caso)      AS total_n,
        3                                AS k_categorias   -- 3 grupos
    FROM caso
    GROUP BY causal_agrupada
) sub
ORDER BY componente_chi2 DESC;

-- Chi-cuadrado total (suma de componentes)
-- Si chi2 > 5.991 (gl=2, α=0.05) → Rechazar H0
SELECT
    'H1 — Estadístico Chi-cuadrado total' AS prueba,
    ROUND(SUM(POW(oi - ei, 2) / ei), 4)  AS chi2_calculado,
    2                                     AS grados_libertad,
    5.991                                 AS valor_critico_005,
    CASE WHEN ROUND(SUM(POW(oi - ei, 2) / ei), 4) > 5.991
         THEN 'RECHAZAR H0 — distribución NO uniforme'
         ELSE 'NO rechazar H0 — distribución uniforme'
    END                                   AS decision
FROM (
    SELECT
        COUNT(DISTINCT case_id)                        AS oi,
        (SELECT COUNT(*) FROM caso) / 3.0              AS ei
    FROM caso
    GROUP BY
        CASE
            WHEN causal_arcosis LIKE '%VIDA UTIL%'  THEN 'P'
            WHEN causal_arcosis LIKE '%DEFECTUOSO%' THEN 'C'
            ELSE 'O'
        END
) t;

-- ─────────────────────────────────────────────────────────────────────
-- H2: Kruskal-Wallis — ¿Productividad igual entre cuadrillas?
-- H0: La mediana de OTs/día es igual en todas las cuadrillas
-- H1: Al menos una cuadrilla tiene mediana diferente
--
-- En SQL se calculan los insumos (OTs/día por cuadrilla). La prueba
-- formal se ejecuta en process_mining_estadistica.py.
-- ─────────────────────────────────────────────────────────────────────
SELECT
    'H2 — Insumos para Kruskal-Wallis: productividad por cuadrilla' AS prueba,
    codigo_cuadrilla,
    ots_ejecutadas,
    dias_activos,
    ots_por_dia,
    ROUND(ots_por_dia, 2)  AS mediana_proxy
FROM v_productividad_cuadrilla
ORDER BY ots_por_dia DESC;

-- ─────────────────────────────────────────────────────────────────────
-- H3: Prueba Z de proporción — Tasa de casos completos > 95%
-- H0: p_completos <= 0.95
-- H1: p_completos >  0.95   (prueba unilateral derecha)
--
-- Estadístico:  Z = (p_hat - p0) / raiz(p0*(1-p0)/n)
-- Valor crítico unilateral al 95%:  +1.645
-- Se rechaza H0 cuando Z > +1.645 (la tasa supera el 95%).
-- ─────────────────────────────────────────────────────────────────────
SELECT
    'H3 — Prueba de proporción: tasa de casos completos' AS prueba,
    SUM(caso_completo)                                   AS x_completos,
    COUNT(*)                                             AS n_total,
    ROUND(SUM(caso_completo) / COUNT(*), 4)              AS p_hat,
    0.95                                                 AS p0_hipotesis,
    -- Error estándar bajo H0
    ROUND(SQRT(0.95 * 0.05 / COUNT(*)), 6)               AS error_estandar,
    -- Límite inferior IC 95% (Wald sobre p_hat)
    ROUND(SUM(caso_completo) / COUNT(*) -
          1.96 * SQRT(SUM(caso_completo) / COUNT(*) *
                      (1 - SUM(caso_completo) / COUNT(*)) / COUNT(*)), 4) AS ic_inferior_95,
    -- Límite superior IC 95% (Wald sobre p_hat)
    ROUND(SUM(caso_completo) / COUNT(*) +
          1.96 * SQRT(SUM(caso_completo) / COUNT(*) *
                      (1 - SUM(caso_completo) / COUNT(*)) / COUNT(*)), 4) AS ic_superior_95,
    -- Estadístico Z para prueba unilateral derecha
    ROUND((SUM(caso_completo) / COUNT(*) - 0.95) /
          SQRT(0.95 * 0.05 / COUNT(*)), 4)               AS z_calculado,
    1.645                                                AS z_critico_unilateral_005,
    CASE WHEN (SUM(caso_completo) / COUNT(*) - 0.95) /
              SQRT(0.95 * 0.05 / COUNT(*)) > 1.645
         THEN 'RECHAZAR H0 — la tasa supera significativamente el 95%'
         ELSE 'NO rechazar H0 — no hay evidencia de superar el 95%'
    END                                                  AS decision
FROM caso;

-- ─────────────────────────────────────────────────────────────────────
-- H4: Kruskal-Wallis — Antigüedad al retiro entre marcas
-- H0: La antigüedad es igual para todas las marcas
-- H1: Al menos una marca tiene antigüedad diferente
--
-- Insumos estadísticos (media, desv. estándar, n por marca).
-- ─────────────────────────────────────────────────────────────────────
SELECT
    'H4 — Insumos para Kruskal-Wallis: antigüedad por marca' AS prueba,
    marca,
    COUNT(*)                                         AS n,
    ROUND(AVG(YEAR(CURDATE()) - anio_fabricacion), 2) AS media_anios,
    ROUND(STDDEV(YEAR(CURDATE()) - anio_fabricacion), 2) AS desv_std,
    MIN(YEAR(CURDATE()) - anio_fabricacion)          AS minimo,
    MAX(YEAR(CURDATE()) - anio_fabricacion)          AS maximo
FROM medidor
WHERE anio_fabricacion IS NOT NULL
  AND tipo_evento_medidor = 'retirado'
  AND marca IS NOT NULL
GROUP BY marca
HAVING COUNT(*) >= 3   -- solo marcas con muestra suficiente
ORDER BY media_anios DESC;

-- ─────────────────────────────────────────────────────────────────────
-- H5: Z-score / carta de control — ¿La caída de febrero es anomalía?
-- H0: La caída es ruido aleatorio normal en la serie mensual
-- H1: La caída es una anomalía estadística (outlier de 3-sigma)
--
-- Método: Z = (xi - mu) / sigma. Se marca anomalía si |Z| > 3.0.
-- ─────────────────────────────────────────────────────────────────────
SELECT
    'H5 — Z-score sobre serie mensual de OTs' AS prueba,
    mes,
    ots_mes,
    media_global,
    desv_global,
    ROUND((ots_mes - media_global) / NULLIF(desv_global, 0), 3) AS z_score,
    3.0                                                          AS umbral_3sigma,
    CASE
        WHEN ABS((ots_mes - media_global) / NULLIF(desv_global, 0)) > 3.0
        THEN 'ANOMALIA — |Z| > 3 sigma'
        WHEN ABS((ots_mes - media_global) / NULLIF(desv_global, 0)) > 2.0
        THEN 'Advertencia — |Z| > 2 sigma'
        ELSE 'Normal'
    END AS clasificacion
FROM (
    SELECT
        DATE_FORMAT(fecha_proceso, '%Y-%m')                          AS mes,
        COUNT(DISTINCT case_id)                                      AS ots_mes,
        AVG(COUNT(DISTINCT case_id)) OVER ()                        AS media_global,
        STDDEV(COUNT(DISTINCT case_id)) OVER ()                     AS desv_global
    FROM caso
    GROUP BY DATE_FORMAT(fecha_proceso, '%Y-%m')
) t
ORDER BY mes;


-- =====================================================================
-- SECCIÓN E — REGISTRO DE RESULTADOS EN hipotesis_resultado
-- Valores validados con la ejecución de process_mining_estadistica.py
-- (327 casos, 1.306 eventos, periodo dic 2025 - abr 2026, α = 0.05).
-- =====================================================================
 
-- H1: Chi-cuadrado (3 categorías: Programado 284, Correctivo 37, Otro 6)
-- chi2 = 425.85, gl = 2, valor crítico 5.991 → RECHAZAR H0
UPDATE hipotesis_resultado SET
    estadistico  = 425.8532,
    gl_n         = 'gl=2, n=327',
    valor_p      = 0.000001,
    decision     = 'Rechazar H0',
    interpretacion =
      'La distribución por causal es altamente no uniforme '
      '(chi2=425.85 >> valor crítico 5.991). El 86.8% de los casos son '
      'cambios programados por fin de vida útil, lo que confirma que el '
      'proceso es predominantemente de mantenimiento planificado, no '
      'reactivo. Respalda la concentración de recursos en campañas de '
      'sustitución masiva programada.'
WHERE hipotesis_id = 'H1';

-- H2: Kruskal-Wallis (productividad por cuadrilla)
-- H = 18.55, p = 0.0175 → RECHAZAR H0
UPDATE hipotesis_resultado SET
    estadistico  = 18.5464,
    gl_n         = 'k cuadrillas con n>=3 días',
    valor_p      = 0.017500,
    decision     = 'Rechazar H0',
    interpretacion =
      'La productividad diaria difiere significativamente entre cuadrillas '
      '(H=18.55, p=0.0175). No todas rinden igual; ver KPI-02 para el '
      'ranking de productividad.'
WHERE hipotesis_id = 'H2';
 
-- H3: Prueba Z de proporción — tasa de casos completos 99.4%
-- n=327, x=325, p_hat=0.9939, Z=3.6411 > 1.645 → RECHAZAR H0
UPDATE hipotesis_resultado SET
    estadistico  = 3.6411,
    gl_n         = 'n=327',
    valor_p      = 0.000100,
    decision     = 'Rechazar H0',
    interpretacion =
      'La tasa de casos completos (99.4%) supera significativamente el '
      'umbral del 95% (Z=3.64, p=0.0001). El IC 95% es [0.9854, 1.0023]. '
      'El proceso de cambio de medidor tiene una tasa de ejecución completa '
      'estadísticamente probada como superior al 95%, lo que indica alta '
      'eficiencia operativa en el cierre de órdenes de trabajo.'
WHERE hipotesis_id = 'H3';

-- H4: Kruskal-Wallis (antigüedad al retiro por marca)
-- H = 543.06, p ~ 0 → RECHAZAR H0
UPDATE hipotesis_resultado SET
    estadistico  = 543.0636,
    gl_n         = 'k marcas con n>=5',
    valor_p      = 0.000001,
    decision     = 'Rechazar H0',
    interpretacion =
      'La antigüedad al retiro difiere significativamente entre marcas '
      '(H=543.06, p~0). Unas marcas se retiran más antiguas que otras; '
      'ver KPI-08 para los promedios por marca.'
WHERE hipotesis_id = 'H4';
 
-- H5: Z-score / carta de control — caída de febrero 2026
-- Serie: dic 7, ene 161, feb 4, mar 22, abr 133. mu=65.4, sigma=75.5
-- Z(feb) = -0.8137; |Z| < 3 → NO rechazar H0 (no es anomalía 3-sigma)
UPDATE hipotesis_resultado SET
    estadistico  = -0.8137,
    gl_n         = 'n=5 meses',
    valor_p      = NULL,
    decision     = 'No rechazar H0',
    interpretacion =
      'Febrero presenta Z=-0.8137; al no superar el umbral de 3 sigma, no '
      'se clasifica como anomalía estadística (la serie de 5 meses infla la '
      'desviación). No obstante, la caída del 97.5% (de 161 a 4 OTs) es el '
      'hallazgo operativo más valioso del proyecto y el KPI-04 la detecta '
      'como alerta de gestión.'
WHERE hipotesis_id = 'H5';


-- =====================================================================
-- SECCIÓN F — TABLERO DE GOBERNANZA DE DATOS
-- =====================================================================
 
-- F1. Estado de calidad de la última ingesta
SELECT
    'Última carga ETL' AS dimension,
    ts_carga,
    completitud_pct,
    casos_generados,
    eventos_generados,
    md5_archivo
FROM data_quality_log
ORDER BY ts_carga DESC
LIMIT 1;
 
-- F2. Cobertura actual del BPMN (4 de 18 actividades = AS-IS)
SELECT * FROM v_cobertura_bpmn;
 
-- F3. Resumen de hipótesis con estado de resolución
SELECT
    hipotesis_id,
    prueba_estadistica,
    nivel_significancia,
    valor_p,
    decision,
    CASE
        WHEN decision = 'Inconcluso'  THEN 'Pendiente de cálculo'
        WHEN decision = 'Rechazar H0' THEN 'H1 aceptada'
        ELSE 'H0 no rechazada'
    END AS estado
FROM hipotesis_resultado
ORDER BY hipotesis_id;
 
-- F4. Inventario de actividades BPMN con su estado operativo
SELECT
    a.activity_id,
    a.nombre_actividad,
    a.pool_responsable,
    a.fase_proceso,
    CASE a.derivable_arcosis WHEN 1 THEN 'AS-IS (ARCOSIS)' ELSE 'TO-BE (digital)' END AS disponibilidad,
    COUNT(e.event_id) AS eventos_en_log
FROM actividad a
LEFT JOIN evento e ON a.activity_id = e.activity_id
GROUP BY a.activity_id, a.nombre_actividad, a.pool_responsable, a.fase_proceso, a.derivable_arcosis
ORDER BY a.derivable_arcosis DESC, a.activity_id;


-- =====================================================================
-- RESUMEN EJECUTIVO FINAL — Una consulta para el informe
-- =====================================================================
SELECT 'KPI-01 OTs/mes máximo'          AS indicador,
       CONCAT(MAX(ots_mes), ' OTs/mes') AS valor,
       'Enero 2026'                      AS observacion
FROM (SELECT COUNT(DISTINCT case_id) AS ots_mes FROM caso
      GROUP BY DATE_FORMAT(fecha_proceso,'%Y-%m')) t
 
UNION ALL SELECT 'KPI-04 Variación crítica detectada',
       '-97.5%', 'Enero→Febrero 2026 — relacionada con H5'
 
UNION ALL SELECT 'KPI-05 Cambios programados',
       CONCAT(ROUND(SUM(CASE WHEN causal_arcosis LIKE '%VIDA UTIL%'
                             THEN 1 ELSE 0 END) * 100.0 / COUNT(*), 1), '%'),
       'Prueba H1: distribución no uniforme confirmada (chi2 >> 5.991)'
FROM caso
 
UNION ALL SELECT 'KPI-06 Tasa casos completos',
       CONCAT(ROUND(SUM(caso_completo) * 100.0 / COUNT(*), 1), '%'),
       'Prueba H3: tasa > 95% confirmada (Z=3.64, p=0.0001)'
FROM caso
 
UNION ALL SELECT 'KPI-09 Cobertura BPMN (AS-IS)',
       CONCAT(ROUND(SUM(derivable_arcosis) * 100.0 / COUNT(*), 1), '%'),
       CONCAT(SUM(derivable_arcosis), ' de ', COUNT(*), ' actividades')
FROM actividad
 
UNION ALL SELECT 'KPI Total casos Event Log',
       CAST(COUNT(DISTINCT case_id) AS CHAR),
       'Dic 2025 – Abr 2026'
FROM caso
 
UNION ALL SELECT 'KPI Total eventos Event Log',
       CAST(COUNT(*) AS CHAR),
       CONCAT('Promedio ', ROUND(COUNT(*) / (SELECT COUNT(DISTINCT case_id) FROM caso), 1), ' por caso')
FROM evento;
