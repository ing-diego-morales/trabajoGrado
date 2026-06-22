"""
=======================================================================
PROYECTO:    Diseño y validación de una arquitectura computacional
             basada en analítica de datos y Process Mining para la
             optimización de procesos en ECAAAS ESP - Saravena
PROCESO:     330 - Solicitud de cambio de medidor
ARCHIVO:     generar_inserts.py
AUTOR:       Diego S. Morales Vera
FECHA:       Junio de 2026
-----------------------------------------------------------------------
DESCRIPCIÓN: Proceso ETL (Extracción, Transformación y Carga) con
             gobernanza de datos. Lee el informe XLS exportado de
             ARCOSIS, lo limpia y valida, y genera el script
             datos_generados.sql con todas las instrucciones INSERT
             listas para importar en la base de datos.
ENTRADAS:    - Informe XLS de ARCOSIS (cambio de medidor, proceso 330)
             - cuadrillas_zonas.csv (catálogo opcional de zonas)
SALIDAS:     - datos_generados.sql (casos, eventos y registro de auditoría)
DEPENDENCIAS: pandas, xlrd==1.2.0, beautifulsoup4, lxml
=======================================================================
"""

import pandas as pd
import os
import sys
import hashlib
from datetime import datetime

# ─── CONFIGURACIÓN ────────────────────────────────────────────────────────────
NOMBRES_POSIBLES = [
    "o.t de descargues y retiros de medidores.xls",
    "o_t_de_descargues_y_retiros_de_medidores.xls",
    "informe.xls",
    "INFORME.xls",
]
ARCHIVO_SALIDA      = "datos_generados.sql"
CATALOGO_CUADRILLAS = "cuadrillas_zonas.csv"
ANNO_ACTUAL         = datetime.now().year
 
# ─── FIX-06: Rango de fechas válido del informe ──────────────────────────────
FECHA_MIN_VALIDA = pd.Timestamp("2025-11-01")
FECHA_MAX_VALIDA = pd.Timestamp("2026-06-30")


# ─── HELPERS SQL ──────────────────────────────────────────────────────────────
# Escapan los valores antes de insertarlos en el SQL: manejan NULL,
# comillas y barras invertidas. Previenen errores de sintaxis e inyección.
def esc(valor):
    if valor is None or (isinstance(valor, float) and pd.isna(valor)):
        return "NULL"
    s = str(valor).strip()
    s = s.replace("\\", "\\\\").replace("'", "\\'")
    return f"'{s}'"
 
def esc_num(valor):
    try:
        return str(int(float(valor)))
    except (ValueError, TypeError):
        return "NULL"


# ─── FIX-06: PARSEO ROBUSTO DE FECHAS AMBIGUAS ───────────────────────────────
def parsear_fecha_robusta(valor_raw):
    """
    Convierte un valor crudo a pd.Timestamp de forma segura.
    Si la fecha queda fuera del rango válido, intenta el intercambio
    día <-> mes (FIX-06), pues el XLS puede traer fechas ambiguas.
    """
    if isinstance(valor_raw, (pd.Timestamp, datetime)):
        ts = pd.Timestamp(valor_raw)
        return _intentar_swap_si_fuera_rango(ts, valor_raw)
 
    texto = str(valor_raw).strip() if valor_raw is not None else ""
    if not texto or texto.lower() in ("nat", "nan", "none", ""):
        return pd.NaT
 
    ts = pd.to_datetime(texto, dayfirst=False, errors="coerce")
    if pd.isna(ts):
        ts = pd.to_datetime(texto, dayfirst=True, errors="coerce")
    if pd.isna(ts):
        return pd.NaT
 
    return _intentar_swap_si_fuera_rango(ts, texto)

def _intentar_swap_si_fuera_rango(ts, valor_original):
    if pd.isna(ts):
        return pd.NaT
    if FECHA_MIN_VALIDA <= ts <= FECHA_MAX_VALIDA:
        return ts
    try:
        ts_swap = pd.Timestamp(year=ts.year, month=ts.day, day=ts.month,
                               hour=ts.hour, minute=ts.minute, second=ts.second)
        if FECHA_MIN_VALIDA <= ts_swap <= FECHA_MAX_VALIDA:
            print(f"  [FIX-06] Fecha corregida: {ts.date()} → {ts_swap.date()} "
                  f"(origen: '{valor_original}')")
            return ts_swap
    except (ValueError, OverflowError):
        pass
    print(f"  [FIX-06 AVISO] Fecha fuera de rango sin solución: "
          f"{ts.date()} (origen: '{valor_original}')")
    return ts

# ─── FIX-01: CATÁLOGO DE ZONAS DE CUADRILLAS ─────────────────────────────────
def cargar_zonas_cuadrillas():
    """
    Carga las zonas geográficas desde cuadrillas_zonas.csv (FIX-01).
    Si el CSV no existe, zona_geografica queda en NULL (no se inventan zonas).
    Formato CSV:  codigo_cuadrilla, zona_geografica, descripcion
    """
    if os.path.exists(CATALOGO_CUADRILLAS):
        try:
            df = pd.read_csv(CATALOGO_CUADRILLAS, dtype=str)
            zonas = {}
            for _, row in df.iterrows():
                zonas[str(row["codigo_cuadrilla"]).strip()] = {
                    "zona": str(row.get("zona_geografica", "")).strip() or None,
                    "desc": str(row.get("descripcion",    "")).strip() or None,
                }
            print(f"[OK] Catálogo de cuadrillas cargado: {len(zonas)} entradas")
            return zonas
        except Exception as e:
            print(f"[AVISO] No se pudo leer {CATALOGO_CUADRILLAS}: {e}")
    else:
        print(f"[AVISO FIX-01] '{CATALOGO_CUADRILLAS}' no encontrado.")
        print("         → zona_geografica se insertará como NULL.")
        print("         → Crea el CSV con columnas: codigo_cuadrilla, zona_geografica, descripcion")
    return {}

# ─── FIX-04: HASH MD5 DEL ARCHIVO FUENTE ─────────────────────────────────────
def md5_archivo(ruta):
    """Calcula el hash MD5 del XLS fuente para trazabilidad de ingestas (FIX-04)."""
    h = hashlib.md5()
    with open(ruta, "rb") as f:
        for bloque in iter(lambda: f.read(8192), b""):
            h.update(bloque)
    return h.hexdigest()

# ─── BÚSQUEDA AUTOMÁTICA DEL ARCHIVO XLS ─────────────────────────────────────
def encontrar_archivo():
    for nombre in NOMBRES_POSIBLES:
        if os.path.exists(nombre):
            print(f"[OK] Archivo encontrado: {nombre}")
            return nombre
    for f in os.listdir("."):
        if f.lower().endswith((".xls", ".xlsx")):
            print(f"[OK] Archivo encontrado automáticamente: {f}")
            return f
    print("\n[ERROR] No se encontró el archivo XLS.")
    sys.exit(1)

# ─── LECTURA DEL XLS (TRES MÉTODOS EN CASCADA) ───────────────────────────────
# El XLS de Crystal Reports es un formato legacy difícil; se intentan
# tres métodos en orden hasta que alguno funcione (robustez ante distintas
# formas en que ARCOSIS exporta el informe).
def leer_xls_metodo1_xlrd(ruta):
    print("  Intentando método 1: xlrd 1.2.0...")
    import xlrd
    libro = xlrd.open_workbook(ruta)
    hoja  = libro.sheet_by_index(0)
    filas = []
    for i in range(hoja.nrows):
        fila = []
        for j in range(hoja.ncols):
            celda = hoja.cell(i, j)
            if celda.ctype == xlrd.XL_CELL_DATE:
                fila.append(xlrd.xldate_as_datetime(celda.value, libro.datemode))
            elif celda.ctype == xlrd.XL_CELL_EMPTY:
                fila.append(None)
            else:
                fila.append(celda.value)
        filas.append(fila)
    return pd.DataFrame(filas)

def leer_xls_metodo2_html(ruta):
    print("  Intentando método 2: parsing HTML...")
    tablas = pd.read_html(ruta, encoding="latin-1", header=None)
    if tablas:
        return tablas[0]
    raise ValueError("No se encontraron tablas en el HTML")

def leer_xls_metodo3_openpyxl(ruta):
    print("  Intentando método 3: openpyxl...")
    return pd.read_excel(ruta, header=None, engine="openpyxl")

def leer_archivo(ruta):
    print(f"\nLeyendo: {ruta}")
    errores = []
    for metodo in [leer_xls_metodo1_xlrd, leer_xls_metodo2_html, leer_xls_metodo3_openpyxl]:
        try:
            df = metodo(ruta)
            print(f"  [OK] {len(df)} filas, {len(df.columns)} columnas")
            return df
        except Exception as e:
            errores.append(str(e))
    print("[ERROR] Ningún método funcionó:")
    for e in errores:
        print(f"  - {e}")
    sys.exit(1)

# ─── PROCESAMIENTO Y LIMPIEZA DEL DATAFRAME ──────────────────────────────────
def procesar_dataframe(df_raw):
    """
    Extrae y transforma los registros del XLS de ARCOSIS.
 
    FIX-06: parseo robusto de fechas con intercambio MM/DD <-> DD/MM.
    FIX-07: detecta la primera sección real del XLS para asignar
            correctamente las filas huérfanas anteriores al primer
            encabezado de agrupación (Crystal Reports a veces lo omite).
    """
    # ── FIX-07: primer pase para detectar la primera sección real ─────────────
    primera_seccion = "DESCONOCIDA"
    for _, row_pre in df_raw.iterrows():
        vals_pre = [v for v in row_pre.tolist()
                    if v is not None
                    and not (isinstance(v, float) and pd.isna(v))
                    and str(v).strip() not in ("", "nan", "None")]
        if len(vals_pre) == 1:
            texto_pre = str(vals_pre[0]).upper().strip()
            if any(k in texto_pre for k in ["INSTALACION", "RETIRO"]):
                partes_pre = texto_pre.split()
                if partes_pre and not partes_pre[-1].isdigit():
                    primera_seccion = str(vals_pre[0]).strip()
                    break
 
    if primera_seccion != "DESCONOCIDA":
        print(f"[FIX-07] Primera sección detectada: '{primera_seccion}'")
        print( "         Las filas anteriores a este encabezado se asignarán a esta sección.")
    else:
        print("[FIX-07 AVISO] No se detectó encabezado de sección — filas previas sin causal.")
 
    agrupacion    = primera_seccion
    registros     = []
    filas_totales = filas_sin_ot = filas_sin_fecha = 0
 
    for _, row in df_raw.iterrows():
        valores = [v for v in row.tolist()
                   if v is not None
                   and not (isinstance(v, float) and pd.isna(v))
                   and str(v).strip() not in ("", "nan", "None")]
 
        # Fila con un solo valor que contiene "INSTALACION"/"RETIRO" = encabezado de sección
        if len(valores) == 1:
            texto = str(valores[0]).upper().strip()
            if any(k in texto for k in ["INSTALACION", "RETIRO"]):
                partes = texto.split()
                if partes and not partes[-1].isdigit():
                    agrupacion = str(valores[0]).strip()
                    continue
 
        # Fila con 10+ valores = fila de datos (una orden de trabajo)
        if len(valores) >= 10:
            filas_totales += 1
            fila = row.tolist()
 
            fecha = parsear_fecha_robusta(fila[0])  # FIX-06
 
            try:
                codigo_u = str(int(float(fila[1]))) if pd.notna(fila[1]) else None
            except Exception:
                codigo_u = str(fila[1]).strip() if pd.notna(fila[1]) else None
 
            try:
                seg1 = str(int(float(fila[2]))) if pd.notna(fila[2]) else ""
            except Exception:
                seg1 = ""
            try:
                seg2 = str(int(float(fila[3]))) if pd.notna(fila[3]) else ""
            except Exception:
                seg2 = ""
 
            try:
                numero_ot = str(int(float(fila[12]))) if pd.notna(fila[12]) else None
            except Exception:
                numero_ot = str(fila[12]).strip() if len(fila) > 12 and pd.notna(fila[12]) else None
 
            if not numero_ot:
                filas_sin_ot += 1
            if pd.isna(fecha):
                filas_sin_fecha += 1
 
            try:
                anio_val = int(float(fila[8])) if pd.notna(fila[8]) else None
            except Exception:
                anio_val = None
 
            try:
                lectura_val = int(float(fila[10])) if pd.notna(fila[10]) else 0
            except Exception:
                lectura_val = 0
 
            registros.append({
                "agrupacion":     agrupacion,
                "fecha":          fecha,
                "codigo_usuario": codigo_u,
                "ruta_seg1":      seg1,
                "ruta_seg2":      seg2,
                "direccion":      str(fila[5]).strip()  if len(fila) > 5  and pd.notna(fila[5])  else None,
                "numero_medidor": str(fila[6]).strip()  if len(fila) > 6  and pd.notna(fila[6])  else None,
                "marca":          str(fila[7]).strip()  if len(fila) > 7  and pd.notna(fila[7])  else None,
                "anio":           anio_val,
                "modelo":         str(fila[9]).strip()  if len(fila) > 9  and pd.notna(fila[9])  else None,
                "lectura":        lectura_val,
                "cuadrilla":      str(fila[11]).strip() if len(fila) > 11 and pd.notna(fila[11]) else None,
                "numero_ot":      numero_ot,
            })
 
    df = pd.DataFrame(registros)
    if df.empty:
        print("[ERROR] No se extrajeron registros del XLS.")
        sys.exit(1)
 
    df["fecha"] = pd.to_datetime(df["fecha"], errors="coerce")
    antes = len(df)
    df = df.dropna(subset=["numero_ot", "fecha"])
    descartados = antes - len(df)
 
    # FIX-06: advertir fechas fuera de rango que no pudieron corregirse
    fuera_rango = df[(df["fecha"] < FECHA_MIN_VALIDA) | (df["fecha"] > FECHA_MAX_VALIDA)]
    if not fuera_rango.empty:
        print(f"\n[FIX-06 ADVERTENCIA] {len(fuera_rango)} registro(s) con fecha fuera de "
              f"{FECHA_MIN_VALIDA.date()} – {FECHA_MAX_VALIDA.date()} sin corrección posible:")
        for _, r in fuera_rango.iterrows():
            print(f"   OT-{r['numero_ot']}  →  {r['fecha'].date()}")
        print("   Verifícalos manualmente en el XLS.")
 
    # FIX-05: reconciliación fuente vs. generados
    print(f"\n{'─'*50}")
    print(f"[RECONCILIACIÓN FIX-05]")
    print(f"  Filas fuente en XLS:    {filas_totales}")
    print(f"  Sin número de OT:       {filas_sin_ot}")
    print(f"  Sin fecha válida:       {filas_sin_fecha}")
    print(f"  Descartados totales:    {descartados}")
    print(f"  Registros válidos:      {len(df)}")
    print(f"  Casos únicos (OTs):     {df['numero_ot'].nunique()}")
    print(f"{'─'*50}\n")
 
    metricas_calidad = {
        "filas_fuente":      filas_totales,
        "registros_validos": len(df),
        "descartados":       descartados,
        "sin_ot":            filas_sin_ot,
        "sin_fecha":         filas_sin_fecha,
        "completitud_pct":   round(len(df) * 100.0 / filas_totales, 2) if filas_totales > 0 else 0,
    }
    return df, metricas_calidad

# ─── GENERACIÓN DEL SQL ───────────────────────────────────────────────────────
# ─── GENERACIÓN DEL ARCHIVO SQL ──────────────────────────────────────────────
def generar_sql(df, archivo_salida, zonas_cat, metricas, hash_md5, ruta_fuente):
    """
    Construye el archivo datos_generados.sql.
 
    Arma todas las líneas del SQL dentro de la lista 'lineas' (cada
    elemento es una línea del archivo) y al final las une y las escribe
    en disco. Incluye el registro de auditoría (FIX-04), el orden
    determinista de eventos (FIX-02) y la definición correcta de caso
    completo (FIX-08).
    """
    ts_carga = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
 
    lineas = [
        "-- =====================================================================",
        "-- DATOS CON GOBERNANZA DE DATOS — ECAAAS ESP Proceso 330",
        f"-- Generado:         {ts_carga}",
        f"-- Archivo fuente:   {ruta_fuente}",
        f"-- MD5 archivo:      {hash_md5}",
        f"-- Registros fuente: {metricas['filas_fuente']}",
        f"-- Registros válidos:{metricas['registros_validos']}",
        f"-- Completitud ETL:  {metricas['completitud_pct']}%",
        "-- =====================================================================",
        "",
        "USE ecaaas_process_mining;",
        "SET FOREIGN_KEY_CHECKS = 0;",
        "",
    ]
 
    # ── FIX-04: tabla de auditoría ─────────────────────────────────────────────
    lineas += [
        "-- ─── FIX-04: TABLA DE AUDITORÍA DE INGESTAS ────────────────────────",
        "CREATE TABLE IF NOT EXISTS data_quality_log (",
        "    log_id            BIGINT AUTO_INCREMENT PRIMARY KEY,",
        "    ts_carga          DATETIME        NOT NULL,",
        "    archivo_fuente    VARCHAR(255),",
        "    md5_archivo       VARCHAR(32),",
        "    filas_fuente      INT,",
        "    registros_validos INT,",
        "    descartados       INT,",
        "    completitud_pct   DECIMAL(5,2),",
        "    casos_generados   INT,",
        "    eventos_generados INT,",
        "    observaciones     TEXT",
        ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;",
        "",
    ]
 
    # ── FIX-02: columna sequence_order ────────────────────────────────────────
    lineas += [
        "-- ─── FIX-02: SEQUENCE_ORDER — ORDEN DETERMINISTA DE EVENTOS ────────",
        "-- ARCOSIS solo guarda fecha, no hora. Sin este campo PM4Py no puede",
        "-- ordenar las actividades de una misma OT y las variantes serían",
        "-- incorrectas. El orden real en el XLS es: A01 → A03 → A02 → A04.",
        "ALTER TABLE evento",
        "    ADD COLUMN IF NOT EXISTS sequence_order TINYINT DEFAULT 1",
        "    COMMENT 'Orden de ejecución: A01=1 (apertura), A03=2 (instalación), A02=3 (retiro), A04=4 (cierre)';",
        "",
    ]
 
    # ── Usuarios ──────────────────────────────────────────────────────────────
    lineas.append("-- ─── USUARIOS ──────────────────────────────────────────────")
    usuarios = df[["codigo_usuario","direccion","ruta_seg1","ruta_seg2"]].drop_duplicates("codigo_usuario")
    for _, u in usuarios.iterrows():
        ruta = f"{u['ruta_seg1']}-{u['ruta_seg2']}"
        lineas.append(
            f"INSERT IGNORE INTO usuario (codigo_usuario, direccion, ruta_lectura) "
            f"VALUES ({esc(u['codigo_usuario'])}, {esc(u['direccion'])}, {esc(ruta)});"
        )
    lineas.append(f"-- Total usuarios: {len(usuarios)}\n")
 
    # ── Cuadrillas (FIX-01) ───────────────────────────────────────────────────
    lineas.append("-- ─── CUADRILLAS (FIX-01: zonas desde catálogo oficial) ─────")
    cuadrillas = df["cuadrilla"].dropna().unique()
    for cu in sorted(cuadrillas):
        info = zonas_cat.get(cu, {})
        zona = esc(info.get("zona"))
        desc = esc(info.get("desc") or f"Cuadrilla operativa {cu}")
        lineas.append(
            f"INSERT IGNORE INTO cuadrilla (codigo_cuadrilla, zona_geografica, descripcion) "
            f"VALUES ({esc(cu)}, {zona}, {desc});"
        )
    lineas.append(f"-- Total cuadrillas: {len(cuadrillas)}\n")
 
    # ── Medidores ─────────────────────────────────────────────────────────────
    lineas.append("-- ─── MEDIDORES ─────────────────────────────────────────────")
    medidores = df[["numero_medidor","marca","anio","modelo","lectura","agrupacion"]].drop_duplicates("numero_medidor")
    for _, m in medidores.iterrows():
        tipo = "retirado" if "RETIRO" in str(m["agrupacion"]).upper() else "instalado"
        lineas.append(
            f"INSERT IGNORE INTO medidor "
            f"(numero_medidor, marca, anio_fabricacion, modelo, lectura_final, tipo_evento_medidor) "
            f"VALUES ({esc(m['numero_medidor'])}, {esc(m['marca'])}, "
            f"{esc_num(m['anio'])}, {esc(m['modelo'])}, "
            f"{esc_num(m['lectura'])}, {esc(tipo)});"
        )
    lineas.append(f"-- Total medidores: {len(medidores)}\n")
 
    # ── Casos y eventos ───────────────────────────────────────────────────────
    lineas.append("-- ─── CASOS Y EVENTOS (FIX-02: sequence_order incluido) ─────")
    total_casos = total_eventos = casos_completos = 0
 
    for numero_ot, grupo in df.groupby("numero_ot"):
        primera = grupo.iloc[0]
        case_id  = f"OT-{numero_ot}"
        causales = grupo["agrupacion"].unique()
        causal   = next((c for c in causales if "INSTALACION" in c.upper()), causales[0])
        fecha    = primera["fecha"].strftime("%Y-%m-%d")
 
        # ── FIX-08: definición correcta de caso_completo ─────────────────────
        # Un cambio de medidor completo requiere RETIRO + INSTALACIÓN.
        # Se exige que el grupo contenga AMBAS causales; así los casos de
        # la variante V2 (instalación sin retiro) quedan como incompletos,
        # dejando la cuenta de completos coherente con Process Mining.
        causales_up   = set(str(ag).upper() for ag in grupo["agrupacion"])
        tiene_retiro  = any("RETIRO"      in c for c in causales_up)
        tiene_inst    = any("INSTALACION" in c for c in causales_up)
        completo      = 1 if (tiene_retiro and tiene_inst) else 0
        if completo:
            casos_completos += 1
 
        lineas.append(
            f"INSERT IGNORE INTO caso "
            f"(case_id, numero_ot, codigo_usuario, codigo_cuadrilla, "
            f"causal_arcosis, fecha_proceso, caso_completo) "
            f"VALUES ({esc(case_id)}, {esc(str(numero_ot))}, "
            f"{esc(primera['codigo_usuario'])}, {esc(primera['cuadrilla'])}, "
            f"{esc(causal)}, '{fecha}', {completo});"
        )
        total_casos += 1
 
        # A01 — apertura (sequence_order = 1)
        ts_min = grupo["fecha"].min().strftime("%Y-%m-%d %H:%M:%S")
        lineas.append(
            f"INSERT INTO evento "
            f"(case_id, activity_id, numero_medidor, timestamp_evt, "
            f"sequence_order, fuente_dato, confiabilidad, observaciones) "
            f"VALUES ({esc(case_id)}, 'A01', NULL, '{ts_min}', "
            f"1, 'arcosis_informe', 'alta', {esc(f'Causal: {causal}')});"
        )
        total_eventos += 1
 
        # A02/A03 — eventos de campo (sequence_order dinámico desde 2)
        # El orden en el XLS es siempre: sección INSTALACION primero, luego RETIRO.
        # Por tanto el sequence_order real es: A03=2 (instalación), A02=3 (retiro).
        seq = 2
        for _, fila in grupo.iterrows():
            agrup = str(fila["agrupacion"]).upper()
            act   = "A03" if "INSTALACION" in agrup else "A02" if "RETIRO" in agrup else None
            if not act:
                continue
            ts = fila["fecha"].strftime("%Y-%m-%d %H:%M:%S")
            lineas.append(
                f"INSERT INTO evento "
                f"(case_id, activity_id, numero_medidor, timestamp_evt, "
                f"sequence_order, fuente_dato, confiabilidad, observaciones) "
                f"VALUES ({esc(case_id)}, '{act}', "
                f"{esc(fila['numero_medidor'])}, '{ts}', "
                f"{seq}, 'arcosis_informe', 'alta', {esc(fila['agrupacion'])});"
            )
            total_eventos += 1
            seq += 1
 
        # A04 — cierre (sequence_order = el último, tras los eventos de campo)
        ts_max = grupo["fecha"].max().strftime("%Y-%m-%d %H:%M:%S")
        lineas.append(
            f"INSERT INTO evento "
            f"(case_id, activity_id, numero_medidor, timestamp_evt, "
            f"sequence_order, fuente_dato, confiabilidad, observaciones) "
            f"VALUES ({esc(case_id)}, 'A04', NULL, '{ts_max}', "
            f"{seq}, 'arcosis_informe', 'alta', 'Cierre derivado del informe Arcosis');"
        )
        total_eventos += 1
 
    # ── FIX-04: registro de auditoría de la carga ─────────────────────────────
    tasa_completitud = round(casos_completos * 100.0 / total_casos, 2) if total_casos > 0 else 0
    obs = (f"Carga ETL proceso 330. FIX-06 (fechas robustas), FIX-07 (primera sección XLS), "
           f"FIX-08 (caso_completo = retiro AND instalación). "
           f"Casos completos: {casos_completos}/{total_casos} ({tasa_completitud}%). "
           f"Rango: {FECHA_MIN_VALIDA.date()} – {FECHA_MAX_VALIDA.date()}.")
 
    lineas += [
        "",
        "-- ─── FIX-04: REGISTRO DE AUDITORÍA ─────────────────────────────────",
        f"INSERT INTO data_quality_log "
        f"(ts_carga, archivo_fuente, md5_archivo, filas_fuente, registros_validos, "
        f"descartados, completitud_pct, casos_generados, eventos_generados, observaciones) "
        f"VALUES ('{ts_carga}', {esc(ruta_fuente)}, {esc(hash_md5)}, "
        f"{metricas['filas_fuente']}, {metricas['registros_validos']}, "
        f"{metricas['descartados']}, {metricas['completitud_pct']}, "
        f"{total_casos}, {total_eventos}, {esc(obs)});",
        "",
        "SET FOREIGN_KEY_CHECKS = 1;",
        "",
        "-- =====================================================================",
        f"-- RESUMEN FINAL",
        f"--   Casos generados:    {total_casos}",
        f"--   Eventos generados:  {total_eventos}",
        f"--   Casos completos:    {casos_completos} / {total_casos} ({tasa_completitud}%)",
        f"--   MD5 fuente:         {hash_md5}",
        "-- =====================================================================",
        "",
        "-- VERIFICACIÓN FINAL (ejecutar en phpMyAdmin):",
        "SELECT 'Casos'          AS tabla, COUNT(*) AS total FROM caso           UNION ALL",
        "SELECT 'Casos_completos',          SUM(caso_completo)  FROM caso        UNION ALL",
        "SELECT 'Eventos',                  COUNT(*)            FROM evento       UNION ALL",
        "SELECT 'Usuarios',                 COUNT(*)            FROM usuario      UNION ALL",
        "SELECT 'Medidores',                COUNT(*)            FROM medidor      UNION ALL",
        "SELECT 'Cargas_auditadas',         COUNT(*)            FROM data_quality_log;",
    ]
 
    with open(archivo_salida, "w", encoding="utf-8") as f:
        f.write("\n".join(lineas))
 
    print(f"\n{'='*60}")
    print(f"[OK] Archivo generado: {archivo_salida}")
    print(f"     Casos:            {total_casos}")
    print(f"     Eventos:          {total_eventos}")
    print(f"     Casos completos:  {casos_completos} / {total_casos} ({tasa_completitud}%)")
    print(f"     MD5 fuente:       {hash_md5}")
    return total_casos, total_eventos


# ─── MAIN ──────────────────────────────────────────────────────
if __name__ == "__main__":
    print("=" * 60)
    print("ETL con Gobernanza de Datos — ECAAAS ESP Proceso 330")
    print("=" * 60)
 
    # Verificación de dependencias antes de iniciar
    falta = False
    for pkg, pip_name in [("xlrd", "xlrd==1.2.0"), ("bs4", "beautifulsoup4"), ("lxml", "lxml")]:
        try:
            __import__(pkg)
            print(f"  [OK] {pkg}")
        except ImportError:
            print(f"  [FALTA] {pkg}  →  pip install {pip_name}")
            falta = True
    if falta:
        sys.exit(1)
 
    ruta         = encontrar_archivo()
    hash_md5     = md5_archivo(ruta)
    zonas_cat    = cargar_zonas_cuadrillas()
    df_raw       = leer_archivo(ruta)
    df, metricas = procesar_dataframe(df_raw)
    generar_sql(df, ARCHIVO_SALIDA, zonas_cat, metricas, hash_md5, ruta)