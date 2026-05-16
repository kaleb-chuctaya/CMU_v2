# Decisiones del proyecto CMU_v2

Registro de diferencias respecto al repositorio original de CMU
(`cmu-delphi/flu-hosp-forecast`), con su justificación.

---

## Objetivo del proyecto

Replicar el modelo CMU-TimeSeries del CDC FluSight en tres fases:
- **Fase 1:** Replicar con datos de EEUU y validar contra outputs del repositorio `cdcepi/Flusight-forecast-data`
- **Fase 2:** Adaptar la capa de datos a fuentes peruanas (MINSA / SUSALUD / vigilancia centinela)
- **Fase 3:** Desarrollar modelo propio y participar en el CDC FluSight Hub

---

## Lenguaje y entorno

| Aspecto | CMU original | CMU_v2 | Razón |
|---|---|---|---|
| Core del modelo | R | R | Se mantiene para fidelidad al original |
| Orquestador | Python (`run.py`) | Python (`run.py`) | Se mantiene |
| Control de versiones | Git + GitHub | Git local → GitHub cuando el pipeline esté funcional | Evitar overhead inicial |

---

## Cambios en `R/imports.R`

### Decisión 1 — Reemplazo de solver
| Eliminado | Agregado | Razón |
|---|---|---|
| `quantgen` | `quantreg` | `quantgen::quantile_lasso` con `lambda=0` es regresión cuantílica estándar; `quantreg::rq()` la implementa sin necesidad de Gurobi (solver comercial). El resultado matemático es idéntico. |

> **Nota:** Con `lambda = 0` no hay penalización LASSO, por lo que el problema
> se reduce a programación lineal estándar. `quantreg` usa el algoritmo de
> Barrodale-Roberts, que es la implementación clásica y libre de regresión
> cuantílica.

### Decisión 2 — Paquetes Delphi internos eliminados
| Eliminado | Razón |
|---|---|
| `evalcast` | Paquete interno de Delphi, no disponible en CRAN. El propio CMU lo reemplazó con `get_predictions_new()` en `utils.R`. No forma parte del pipeline activo. |
| `hubValidations` | Valida el formato de submission al FluSight Hub. Estaba comentado en `run.R` del CMU original. Se incorporará en Fase 3. |

### Decisión 3 — Herramientas de desarrollo eliminadas
| Eliminado | Razón |
|---|---|
| `languageserver` | Servidor de lenguaje R para VSCode. Herramienta del entorno del desarrollador, no del pipeline. |
| `pak` | Instalador alternativo de paquetes R. Solo útil al configurar el entorno, no en ejecución. |
| `rspm` | Cliente de RStudio Package Manager. Configuración del entorno Delphi, irrelevante para el modelo. |

---

## Cambios en `R/utils.R`

| Cambio | Razón |
|---|---|
| Se elimina `manage_forecast_cache()` | Usaba `aws.s3` para sincronizar con un bucket S3 interno de Delphi. No aplica fuera de su infraestructura. El caché local (archivos en `cache/`) es suficiente. |
| Se corrige `process_healthdata()`: `transmute(geo_value = abbr)` → `select(geo_value = abbr, pop)` | Bug en el original: `transmute` descarta todas las columnas excepto la nueva, por lo que `pop` no quedaba disponible para el `mutate` posterior. Con `select` se conservan ambas columnas. |
| `get_flusight_location_data()` apunta a `cdcepi/FluSight-forecast-hub` | El original apuntaba al fork `cmu-delphi/FluSight-forecast-hub`. Se usa el repositorio oficial del CDC para mayor estabilidad. |

---

## Por documentar

- Cambios en `approx-cdf.R`
- Cambios en `quantgen.R` (adaptación de quantgen → quantreg)
- Cambios en `ensemble.R`
- Cambios en `train_model.R`
- Cambios en `naive_direction_forecaster.R`
- Cambios en `run.R`
- Adaptaciones para datos de Perú (Fase 2)
