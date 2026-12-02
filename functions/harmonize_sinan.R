#' Compile and harmonize SINAN individual notification files
#'
#' Every SINAN disease file shares the fields of the individual notification
#' form ("Notificacao Individual"). This file recodes those shared fields
#' following ~/Dados/SINAN/DIC_DADOS_NET---Notificao-Individual_rev.pdf
#' (SINAN NET v5.0, revised Nov/2018). Disease specific columns are kept
#' untouched (as character) to be recoded later with each disease dictionary.
#'
#' Column names are kept as in the DBF (lowercase), because the disease
#' dictionaries refer to them by these names.
#'
#' Requires functions/datasus_io.R (read_datasus_file) and the packages
#' tidyverse, read.dbc and arrow.


# Shared fields of the notification form, grouped by how they are harmonized ----

# Dates (dd/mm/aaaa in the form; yyyy-mm-dd in the files)
sinan_date_vars <- c(
  "dt_notific", "dt_sin_pri", "dt_diag", "dt_nasc", "dt_invest", "dt_obito",
  "dt_encerra", "dt_digita", "dt_transus", "dt_transdm", "dt_transsm",
  "dt_transrm", "dt_transrs", "dt_transse"
)

# Numbers: year, year of birth and epidemiological weeks (AAAASS)
sinan_integer_vars <- c("nu_ano", "ano_nasc", "sem_not", "sem_pri", "sem_diag")

# Classificacao final, criterio de confirmacao and evolucao have codes that
# change by disease (Anexo I of the dictionary): they are converted to integer
# here and labeled with each disease dictionary.
sinan_annex_vars <- c("classi_fin", "criterio", "evolucao")

# Codes from external tables (IBGE, CNES, CID-10, CBO, countries) are kept as
# character, so leading zeros are not lost: id_agravo, sg_uf_not, id_municip,
# id_regiona, id_unidade, sg_uf, id_mn_resi, id_rg_resi, id_pais, id_ocupa_n,
# coufinf, copaisinf, comuninf.


# Helpers ----

parse_int <- function(x) suppressWarnings(as.integer(x))

parse_date <- function(x) {
  # Files come as yyyy-mm-dd or yyyymmdd; the form uses dd/mm/yyyy
  suppressWarnings(as.Date(lubridate::parse_date_time(
    x, orders = c("Ymd", "dmY"), quiet = TRUE
  )))
}

# Epidemiological week as AAAASS, as SINAN computes SEM_NOT and SEM_PRI
epi_week <- function(date) {
  lubridate::epiyear(date) * 100L + lubridate::epiweek(date)
}

# Look up integer codes in a named vector of labels; other codes become NA
remap <- function(x, labels) {
  unname(labels[as.character(parse_int(x))])
}

#' Age in years from NU_IDADE_N
#'
#' The first digit is the unit (1 hour, 2 day, 3 month, 4 year) and the other
#' three digits the value: 3009 = nine months, 4018 = eighteen years.
#' Unknown units and ages above 120 years are set to NA.
decode_idade <- function(nu_idade_n) {
  code <- parse_int(nu_idade_n)
  unit <- code %/% 1000
  divisor <- c(24 * 365.25, 365.25, 12, 1)[dplyr::if_else(unit %in% 1:4, unit, NA)]
  idade <- (code %% 1000) / divisor
  dplyr::if_else(idade > 120, NA_real_, idade)
}


# Labels of the shared fields (codes not listed, including 9 Ignorado, become NA)
sinan_labels <- list(
  tp_not = c("1" = "Negativa", "2" = "Individual", "3" = "Surto",
             "4" = "Agregado"),

  cs_gestant = c("1" = "1o trimestre", "2" = "2o trimestre",
                 "3" = "3o trimestre", "4" = "Idade gestacional ignorada",
                 "5" = "Nao", "6" = "Nao se aplica"),

  cs_raca = c("1" = "Branca", "2" = "Preta", "3" = "Amarela", "4" = "Parda",
              "5" = "Indigena"),

  cs_escol_n = c("0" = "Analfabeto",
                 "1" = "1a a 4a serie incompleta do EF",
                 "2" = "4a serie completa do EF",
                 "3" = "5a a 8a serie incompleta do EF",
                 "4" = "Ensino fundamental completo",
                 "5" = "Ensino medio incompleto",
                 "6" = "Ensino medio completo",
                 "7" = "Educacao superior incompleta",
                 "8" = "Educacao superior completa",
                 "10" = "Nao se aplica"),

  cs_zona = c("1" = "Urbana", "2" = "Rural", "3" = "Periurbana"),

  tpautocto = c("1" = "Sim", "2" = "Nao", "3" = "Indeterminado"),

  doenca_tra = c("1" = "Sim", "2" = "Nao"),

  cs_flxret = c("0" = "Nao", "1" = "Habilitado para envio", "2" = "Enviado"),

  migrado_w = c("1" = "Migrado do Sinan Windows")
)

# Fields where blank means the same as 0 ("0 ou branco")
sinan_labels_blank0 <- list(
  nduplic_n = c("0" = "Nao identificado", "1" = "Nao e duplicidade",
                "2" = "Duplicidade"),
  in_vincula = c("0" = "Nao vinculado", "1" = "Vinculado")
)
# Violence files call NDUPLIC_N "nduplic"
sinan_labels_blank0$nduplic <- sinan_labels_blank0$nduplic_n


#' Recode the shared fields of a SINAN notification
#'
#' Only the shared fields present in `df` are changed; every other column is
#' kept as it is. "Ignorado" (9 / I) and codes not in the dictionary become NA.
#' NU_ANO, SEM_NOT and SEM_PRI are filled from their dates when blank (they
#' are blank in the violence files), as the dictionary defines them.
#'
#' @param df A data frame from read_datasus_file() (character columns,
#'   lowercase names).
#' @return The same data frame with harmonized shared fields and a new column
#'   `idade_anos` (age in years) after `nu_idade_n`.
recode_sinan_common <- function(df) {

  df <- df |>
    dplyr::mutate(
      idade_anos = if ("nu_idade_n" %in% names(df)) decode_idade(nu_idade_n) else NA_real_,
      .after = dplyr::any_of("nu_idade_n")
    ) |>
    dplyr::mutate(
      dplyr::across(dplyr::any_of("nu_idade_n"), parse_int),
      dplyr::across(dplyr::any_of(sinan_date_vars), parse_date),
      dplyr::across(dplyr::any_of(c(sinan_integer_vars, sinan_annex_vars)), parse_int),
      dplyr::across(dplyr::any_of("cs_sexo"),
                    ~ unname(c(M = "Masculino", F = "Feminino")[toupper(.x)]))
    )

  # Fields computed by the system from a date
  derived <- list(nu_ano = c("dt_notific", "year"),
                  sem_not = c("dt_notific", "week"),
                  sem_pri = c("dt_sin_pri", "week"),
                  sem_diag = c("dt_diag", "week"))
  for (var in names(derived)) {
    date_var <- derived[[var]][1]
    if (var %in% names(df) && date_var %in% names(df)) {
      from_date <- if (derived[[var]][2] == "year") {
        lubridate::year(df[[date_var]])
      } else {
        epi_week(df[[date_var]])
      }
      df[[var]] <- dplyr::coalesce(df[[var]], as.integer(from_date))
    }
  }

  for (var in intersect(names(sinan_labels), names(df))) {
    df[[var]] <- remap(df[[var]], sinan_labels[[var]])
  }
  for (var in intersect(names(sinan_labels_blank0), names(df))) {
    labels <- sinan_labels_blank0[[var]]
    df[[var]] <- dplyr::coalesce(remap(df[[var]], labels), labels[["0"]])
  }

  df
}


#' List the yearly files of one SINAN disease
#'
#' Looks for files named <PREFIX>BR<yy>.<ext> in any subfolder of `root`.
#' Consolidated files (e.g. 2022_07_13_LEPT_consolidated.csv), zips with many
#' years and the `compiled` folders are ignored, since they repeat the yearly
#' files. When one year exists in more than one format, a single file is kept
#' (dbc first, the original DATASUS format).
#'
#' @param prefix The 4 letter code of the disease (e.g. "TUBE").
#' @param root Folder with the SINAN data.
#' @return A tibble with one row per year: path, ano and formato.
list_sinan_files <- function(prefix, root = "~/Dados/SINAN") {
  formats <- c("dbc", "csv.zip", "csv", "txt")
  pattern <- paste0("^", prefix, "BR(\\d{2})\\.(dbc|csv\\.zip|csv|txt)$")

  files <- list.files(root, pattern = pattern, recursive = TRUE,
                      full.names = TRUE, ignore.case = TRUE)
  files <- files[!grepl("/compiled/", files)]

  tibble::tibble(path = files) |>
    dplyr::mutate(
      yy = as.integer(stringr::str_match(basename(path), "BR(\\d{2})\\.")[, 2]),
      ano = dplyr::if_else(yy > 50, 1900L + yy, 2000L + yy),
      formato = tolower(stringr::str_match(basename(path), "\\d{2}\\.(.+)$")[, 2]),
      prioridade = match(formato, formats)
    ) |>
    dplyr::arrange(ano, prioridade) |>
    dplyr::distinct(ano, .keep_all = TRUE) |>
    dplyr::select(path, ano, formato)
}


#' Compile one SINAN disease
#'
#' Reads each yearly file, harmonizes the shared fields with
#' recode_sinan_common() and writes one parquet file per year to
#' <disease folder>/compiled/sinan_<prefix>/. Files are processed one at a
#' time, so large diseases (dengue) do not need to fit in memory at once.
#' Columns change between years: read the result with
#' arrow::open_dataset(dir, unify_schemas = TRUE).
#'
#' @param prefix The 4 letter code of the disease (e.g. "TUBE").
#' @param root Folder with the SINAN data.
#' @return A tibble with the number of rows and columns written per year.
compile_sinan <- function(prefix, root = "~/Dados/SINAN") {
  files <- list_sinan_files(prefix, root)
  if (nrow(files) == 0) {
    warning("No files found for ", prefix)
    return(invisible(NULL))
  }

  out_dir <- file.path(dirname(files$path[1]), "compiled",
                       paste0("sinan_", tolower(prefix)))
  dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

  purrr::pmap_dfr(files, function(path, ano, formato) {
    message(prefix, " ", ano, ": ", basename(path))
    data <- read_datasus_file(path) |> recode_sinan_common()
    arrow::write_parquet(data, file.path(out_dir, paste0(prefix, "_", ano, ".parquet")))
    tibble::tibble(agravo = prefix, ano = ano, arquivo = basename(path),
                   linhas = nrow(data), colunas = ncol(data))
  })
}
