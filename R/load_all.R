# =============================================================================
# load_all.R
# Carga todos los módulos del directorio R/ excepto a sí mismo.
# Equivalente exacto al CMU original.
# =============================================================================

for (file in list.files(here::here("R/"), full.names = TRUE)) {
  if (basename(file) != "load_all.R") {
    source(file)
  }
}
