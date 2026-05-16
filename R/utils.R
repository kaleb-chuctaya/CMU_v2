# =============================================================================
# utils.R
# Funciones de utilidad del pipeline: fechas, datos, post-procesamiento.
#
# Diferencias con CMU original:
#   - Se elimina manage_forecast_cache() — usaba AWS S3 interno de Delphi
#   - Se corrige process_healthdata(): transmute → select para conservar pop
#   - get_flusight_location_data() apunta al repo oficial del CDC (no fork CMU)
# =============================================================================


# -----------------------------------------------------------------------------
# BLOQUE 1: Utilidades de fechas
# Idéntico al CMU original.
# -----------------------------------------------------------------------------

#' Retorna la próxima ocurrencia de un día de semana dado.
#' Si hoy es ese día, retorna hoy. Día 0 = sábado (convención lubridate).
get_next_weekday <- function(date, wday) {
  return(as.Date(date) + (wday - lubridate::wday(date)) %% 7)
}

#' Retorna la ocurrencia anterior de un día de semana dado.
#' Si hoy es ese día, retorna hoy.
get_previous_weekday <- function(date, wday) {
  return(as.Date(date) + (((wday - lubridate::wday(date)) %% 7) - 7) +
           7 * (wday == lubridate::wday(date)))
}


# -----------------------------------------------------------------------------
# BLOQUE 2: Descarga y procesamiento de datos HHS
#
# CMU original: get_health_data() + process_healthdata()
# Sin cambios en la lógica. Se corrige un bug menor en process_healthdata().
# -----------------------------------------------------------------------------

#' Descarga datos de hospitalizaciones de HealthData.gov
#'
#' Consulta el archivo de metadatos del dataset NHSN en HealthData.gov para
#' encontrar la versión más reciente disponible a la fecha `as_of`. Luego
#' descarga el CSV correspondiente y lo cachea localmente.
#'
#' @param as_of Date — fecha de referencia para la consulta (as_of date)
#' @return tibble con columnas: geo_value, time_value, value
get_health_data <- function(as_of) {
  checkmate::assert_date(as_of, min.len = 1, max.len = 1)

  cache_path <- here::here("cache", "healthdata")
  if (!dir.exists(cache_path)) {
    dir.create(cache_path, recursive = TRUE)
  }

  # Descarga o carga desde caché el índice de versiones del dataset
  metadata_path <- here::here(cache_path, "metadata.csv")
  if (!file.exists(metadata_path)) {
    meta_data <- readr::read_csv(
      paste0(
        "https://healthdata.gov/resource/qqte-vkut.csv",
        "?$query=SELECT%20update_date%2C%20days_since_update%2C%20user%2C%20",
        "rows%2C%20row_change%2C%20columns%2C%20column_change%2C%20",
        "metadata_published%2C%20metadata_updates%2C%20column_level_metadata",
        "%2C%20column_level_metadata_updates%2C%20archive_link%20",
        "ORDER%20BY%20update_date%20DESC%20LIMIT%2010000"
      ),
      show_col_types = FALSE
    )
    readr::write_csv(meta_data, metadata_path)
  } else {
    meta_data <- readr::read_csv(metadata_path, show_col_types = FALSE)
  }

  # Selecciona la versión más reciente disponible hasta as_of
  most_recent_row <- meta_data %>%
    dplyr::filter(update_date <= as_of + 1) %>%
    dplyr::arrange(desc(update_date)) %>%
    dplyr::slice(1)

  if (nrow(most_recent_row) == 0) {
    cli::cli_abort("No hay datos disponibles para la fecha indicada: {as_of}")
  }

  # Descarga o carga desde caché el CSV de esa versión
  data_filepath <- here::here(
    cache_path,
    sprintf("g62h-syeh-%s.csv", as.Date(most_recent_row$update_date))
  )
  if (!file.exists(data_filepath)) {
    data <- readr::read_csv(most_recent_row$archive_link, show_col_types = FALSE)
    readr::write_csv(data, data_filepath)
  } else {
    data <- readr::read_csv(data_filepath, show_col_types = FALSE)
  }

  # Transforma al formato estándar del pipeline
  # La columna es "previous_day": se resta 1 día para alinear con la fecha real
  data %>%
    dplyr::transmute(
      geo_value  = tolower(state),
      time_value = date - 1L,
      value      = previous_day_admission_influenza_confirmed
    ) %>%
    # Agrega nivel nacional (US) como suma de estados, ignorando NAs
    dplyr::bind_rows(
      (.) %>%
        dplyr::group_by(time_value) %>%
        dplyr::summarize(geo_value = "us", value = sum(value, na.rm = TRUE))
    )
}


#' Procesa los datos crudos de HHS hacia la señal de entrada del modelo
#'
#' Aplica:
#'   1. Relleno de días faltantes (complete)
#'   2. Rolling sum de 7 días (epi_slide)
#'   3. Normalización por población: valor / 7 / pop * 100,000
#'
#' @param data tibble resultado de get_health_data()
#' @return tibble con la señal confirmed_admissions_influenza_1d_prop_7dav
#'
#' DIFERENCIA CMU: se corrige transmute(geo_value = abbr) → select(geo_value = abbr, pop)
#' para que la columna pop quede disponible en el mutate posterior.
process_healthdata <- function(data) {
  data %>%
    dplyr::group_by(geo_value) %>%
    tidyr::complete(time_value = tidyr::full_seq(time_value, period = 1L)) %>%
    dplyr::ungroup() %>%
    epiprocess::as_epi_df() %>%
    dplyr::group_by(geo_value) %>%
    epiprocess::epi_slide(
      before = 6L,
      ~ if (nrow(.x) == 7L) sum(.x$value) else NA_real_
    ) %>%
    dplyr::ungroup() %>%
    as_tibble() %>%
    dplyr::left_join(
      # CORRECCIÓN: select() en lugar de transmute() para conservar pop
      epiprocess::state_census %>%
        dplyr::select(geo_value = abbr, pop),
      by = "geo_value"
    ) %>%
    dplyr::mutate(
      value      = slide_value / 7 / pop * 100e3,
      slide_value = NULL
    ) %>%
    dplyr::select(-pop)
}


# -----------------------------------------------------------------------------
# BLOQUE 3: Datos de ubicaciones y población
#
# get_flusight_location_data(): apunta al repo oficial del CDC en lugar del
#   fork interno de CMU (cmu-delphi/FluSight-forecast-hub).
# get_state_data(): sin cambios, lee desde delphi_utils en GitHub.
# -----------------------------------------------------------------------------

#' Carga metadatos de ubicaciones del FluSight Hub (CDC oficial)
#'
#' DIFERENCIA CMU: URL apunta a cdcepi/FluSight-forecast-hub en lugar del
#' fork cmu-delphi/FluSight-forecast-hub.
get_flusight_location_data <- function() {
  readr::read_csv(
    paste0(
      "https://raw.githubusercontent.com/cdcepi/FluSight-forecast-hub/",
      "main/auxiliary-data/locations.csv"
    ),
    col_types = readr::cols(
      abbreviation  = readr::col_character(),
      location      = readr::col_character(),
      location_name = readr::col_character(),
      population    = readr::col_integer(),
      count_rate1   = readr::col_integer(),
      count_rate2   = readr::col_integer(),
      count_rate2p5 = readr::col_integer(),
      count_rate3   = readr::col_integer(),
      count_rate4   = readr::col_integer(),
      count_rate5   = readr::col_integer(),
    ),
    col_select = c(
      abbreviation, location, location_name, population,
      count_rate1, count_rate2, count_rate2p5,
      count_rate3, count_rate4, count_rate5
    )
  ) %>%
    dplyr::mutate(
      increase_count_1_thresh   = pmax(count_rate1,   10),
      increase_count_2_thresh   = pmax(count_rate2,   10),
      increase_count_2p5_thresh = pmax(count_rate2p5, 10),
      increase_count_3_thresh   = pmax(count_rate3,   10),
      increase_count_4_thresh   = pmax(count_rate4,   10),
      increase_count_5_thresh   = pmax(count_rate5,   10),
      geo_type  = dplyr::if_else(location == "US", "nation", "state"),
      geo_value = dplyr::if_else(
        location == "US",
        "us",
        tolower(covidcast::fips_to_abbr(location))
      )
    )
}

#' Carga datos de población estatal desde delphi_utils (GitHub)
#' Idéntico al CMU original.
get_state_data <- function() {
  readr::read_csv(
    paste0(
      "https://raw.githubusercontent.com/cmu-delphi/covidcast-indicators/",
      "main/_delphi_utils_python/delphi_utils/data/2020/state_pop.csv"
    ),
    show_col_types = FALSE
  ) %>%
    dplyr::rename(geo_value = state_id) %>%
    dplyr::select(-state_name)
}


# -----------------------------------------------------------------------------
# BLOQUE 4: Post-procesamiento de predicciones
# Idéntico al CMU original.
# -----------------------------------------------------------------------------

#' Convierte predicciones de prop/100k a conteos semanales y agrega a US
#'
#' Pasos:
#'   1. Desescala: value * pop / 100,000 * 7  →  conteo semanal por estado
#'   2. Agrega a nivel US (suma de estados)
#'   3. Corrección non-crossing en US (garantiza monotonicidad de cuantiles)
get_postprocessed_forecasts <- function(preds_state) {
  incidence_rate <- 100000
  state_pop      <- get_state_data()

  # Desescala a conteos semanales por estado
  preds_state_processed <- preds_state %>%
    dplyr::inner_join(state_pop, by = "geo_value") %>%
    dplyr::transmute(
      geo_value      = geo_value,
      reference_date = forecast_date,
      target         = "wk inc flu hosp",
      horizon        = (target_end_date - forecast_date) / 7,
      target_end_date = target_end_date,
      location       = state_code,
      output_type    = "quantile",
      output_type_id = quantile,
      value          = value * pop / incidence_rate * 7,
    ) %>%
    {
      assertthat::assert_that(
        all(as.numeric(.$horizon, units = "days") ==
              round(as.numeric(.$horizon, units = "days")))
      )
      .$horizon <- as.numeric(.$horizon, units = "days")
      .
    }

  # Agrega a nivel US
  preds_us_unsorted <- preds_state_processed %>%
    dplyr::group_by(
      reference_date, target, horizon, target_end_date,
      output_type, output_type_id
    ) %>%
    dplyr::summarize(location = "US", value = sum(value), .groups = "drop") %>%
    dplyr::ungroup()

  # Corrección non-crossing para US
  preds_us_list <- preds_us_unsorted %>%
    dplyr::group_split(reference_date, target_end_date, output_type)

  for (idx in seq_along(preds_us_list)) {
    preds_us_list[[idx]]$output_type_id <- sort(preds_us_list[[idx]]$output_type_id)
    preds_us_list[[idx]]$value          <- sort(preds_us_list[[idx]]$value)
  }

  preds_us <- dplyr::bind_rows(preds_us_list) %>%
    dplyr::mutate(geo_value = "us")

  dplyr::bind_rows(preds_state_processed, preds_us) %>%
    dplyr::mutate(
      data_source      = "hhs",
      signal           = "confirmed_admissions_influenza_1d_7dav",
      forecaster       = "flu-model",
      incidence_period = "day",
    ) %>%
    dplyr::arrange(
      location, reference_date, target, horizon, output_type, output_type_id
    )
}


# -----------------------------------------------------------------------------
# BLOQUE 5: Wrappers del forecaster
# Idéntico al CMU original.
# -----------------------------------------------------------------------------

#' Reemplazo de evalcast::get_predictions
#' Ejecuta el forecaster y adjunta metadatos al resultado.
get_predictions_new <- function(
    df_list,
    forecaster,
    name_of_forecaster,
    forecast_date,
    response_data_source = "hhs",
    response_data_signal = "confirmed_admissions_influenza_1d_prop_7dav",
    incidence_period     = "day",
    forecaster_args      = list()) {

  out <- rlang::inject(
    forecaster(df_list = df_list, forecast_date = forecast_date, !!!forecaster_args)
  ) %>%
    dplyr::mutate(
      forecaster       = name_of_forecaster,
      forecast_date    = forecast_date,
      data_source      = response_data_source,
      signal           = response_data_signal,
      target_end_date  = forecast_date + ahead,
      incidence_period = incidence_period,
    )

  class(out) <- c("predictions_cards", class(out))
  out
}

#' Wrapper de epidatr::pub_covidcast con salida formateada
get_data <- function(source, signal, start_date, forecast_date) {
  epidatr::pub_covidcast(
    source,
    signal,
    "state",
    "day",
    "*",
    epidatr::epirange(start_date, forecast_date),
    as_of = strftime(forecast_date, format = "%Y-%m-%d")
  ) %>%
    {
      if (nrow(.) == 0) {
        stop(sprintf(
          "Sin datos: source=%s, signal=%s, start=%s, forecast=%s",
          source, signal, start_date, forecast_date
        ))
      }
      .
    } %>%
    dplyr::rename("data_source" = "source") %>%
    dplyr::select(-direction) %>%
    covidcast::as.covidcast_signal(signal)
}

#' Filtra el df_list a un subconjunto de geografías
make_forecaster_filter_geos <- function(forecaster, include_geos) {
  function(df_list, forecast_date, ...) {
    forecaster(
      purrr::map(df_list, ~ dplyr::filter(.x, geo_value %in% include_geos)),
      forecast_date,
      ...
    )
  }
}

#' Limita los datos de entrenamiento a una ventana temporal
make_forecaster_use_data_window <- function(forecaster, window) {
  function(df_list, forecast_date, ...) {
    dots   <- list(...)
    offset <- 1 - max(dots$ahead) - max(dots$lags) - window
    forecaster(
      purrr::map(df_list, ~ dplyr::filter(.x, time_value >= forecast_date + offset)),
      forecast_date,
      ...
    )
  }
}

#' Impone una latencia mínima en los datos de entrenamiento
make_latency_enforced_forecaster <- function(forecaster, min_latency_to_enforce) {
  function(df_list, forecast_date, ...) {
    forecaster(
      purrr::map(df_list, ~ dplyr::filter(.x, time_value <= forecast_date - min_latency_to_enforce)),
      forecast_date,
      ...
    )
  }
}
