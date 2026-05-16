# =============================================================================
# imports.R
# Carga todas las librerías necesarias para el pipeline.
#
# Diferencia con CMU original:
#   - Se reemplaza `quantgen` (requiere Gurobi) por `quantreg`
#   - Se eliminan paquetes de infraestructura interna de Delphi:
#     evalcast, hubValidations, languageserver, pak, rspm
# =============================================================================

# Manipulación de datos
library(dplyr)
library(tidyr)
library(tibble)
library(readr)
library(data.table)
library(purrr)
library(lubridate)
library(zoo)           # na.locf() para imputación de series de tiempo

# Pipes
library(magrittr)      # %>%
library(pipeR)         # %>>% usado en ensemble.R

# Paths y sistema de archivos
library(here)
library(fs)

# Señales epidemiológicas (Delphi)
library(epidatr)       # descarga de datos vía API Delphi Epidata
library(epiprocess)    # as_epi_df(), epi_slide()
library(covidcast)     # as.covidcast_signal(), aggregate_signals()

# Modelo — reemplazo de quantgen + Gurobi
library(quantreg)      # rq() — regresión cuantílica estándar (libre)

# Utilidades
library(assertthat)    # assert_that()
library(checkmate)     # assert_date(), assert_integerish()
library(rlang)         # inject(), fn_fmls()
library(glue)          # strings interpolados
library(cli)           # mensajes de consola formateados

# Visualización
library(ggplot2)

# Entorno
library(dotenv)        # carga variables de .env
