#' Harmonize SISVAN nutritional status microdata
#'
#' The yearly SISVAN files (~7-17 GB of csv each) do not fit in memory, so
#' each zip is streamed in chunks, recoded with `recode_sisvan()` and written
#' as parquet parts of a dataset partitioned by year.
#' Labels follow ~/Dados/SISVAN/dicionario/Dicionario_SISVAN.pdf.


# Column names of the raw csv, in file order (the header is the same in all years)
sisvan_raw_names <- c(
  "co_acompanhamento", "co_pessoa_sisvan", "st_participa_andi",
  "co_municipio_ibge", "sg_uf", "no_municipio", "co_cnes", "nu_idade_ano",
  "nu_fase_vida", "ds_fase_vida", "sg_sexo", "co_raca_cor", "ds_raca_cor",
  "co_povo_comunidade", "ds_povo_comunidade", "co_escolaridade",
  "ds_escolaridade", "dt_acompanhamento", "nu_competencia", "nu_peso",
  "nu_altura", "ds_imc", "ds_imc_pre_gestacional", "peso_x_idade",
  "peso_x_altura", "cri_altura_x_idade", "cri_imc_x_idade",
  "ado_altura_x_idade", "ado_imc_x_idade", "co_estado_nutri_adulto",
  "co_estado_nutri_idoso", "co_estado_nutri_imc_semgest",
  "co_sistema_origem_acomp", "ds_sistema_origem_acomp"
)


# Numbers come with "." or "," as decimal separator, even within the same file
parse_num <- function(x) suppressWarnings(as.numeric(chartr(",", ".", x)))
parse_int <- function(x) as.integer(parse_num(x))


#' Recode SISVAN variables
#'
#' @param df A data frame with the raw SISVAN columns (`sisvan_raw_names`),
#'   all read as character.
#' @return A data frame with harmonized names, types and labels.
recode_sisvan <- function(df) {

  remap <- function(col, ...) {
    dplyr::case_match(col, ..., .default = NA)
  }

  # Children/adolescent indices share the same categories
  remap_estatura <- function(col) {
    remap(col,
          "Muito baixa estatura para idade" ~ "Muito baixa estatura para a idade",
          "Baixa estatura para idade" ~ "Baixa estatura para a idade",
          "Estatura adequada para a idade" ~ "Estatura adequada para a idade"
    )
  }
  remap_imc_idade <- function(col) {
    remap(col,
          "Magreza acentuada" ~ "Magreza acentuada",
          "Magreza" ~ "Magreza",
          "Eutrofia" ~ "Eutrofia",
          "Risco de sobrepeso" ~ "Risco de sobrepeso",
          "Sobrepeso" ~ "Sobrepeso",
          "Obesidade" ~ "Obesidade"
    )
  }

  df |>
    dplyr::mutate(
      # Identification and place
      id_pessoa = co_pessoa_sisvan,
      participa_andi = dplyr::case_match(st_participa_andi,
                                         "S" ~ "Sim",
                                         "N" ~ "Nao",
                                         .default = st_participa_andi),
      municipio_acompanhamento = co_municipio_ibge,
      uf = sg_uf,
      cnes = co_cnes,

      # Demographics
      idade = parse_int(nu_idade_ano),
      fase_vida = remap(parse_int(nu_fase_vida),
                        1 ~ "Menor de 6 meses",
                        2 ~ "6 meses a 2 anos",
                        3 ~ "2 a 5 anos",
                        4 ~ "5 a 7 anos",
                        5 ~ "7 a 10 anos",
                        6 ~ "Adolescente",
                        7 ~ "Adulto",
                        8 ~ "Idoso"
      ),
      sexo = remap(sg_sexo, "F" ~ "F", "M" ~ "M"),
      # "X" (invalid) and 99 (no information) become NA
      raca_cor = remap(parse_int(co_raca_cor),
                       1 ~ "Branca",
                       2 ~ "Preta",
                       3 ~ "Amarela",
                       4 ~ "Parda",
                       5 ~ "Indigena"
      ),
      povo_comunidade = remap(parse_int(co_povo_comunidade),
                              1 ~ "Povos quilombolas",
                              2 ~ "Agroextrativistas",
                              3 ~ "Caatingueiros",
                              4 ~ "Caicaras",
                              5 ~ "Comunidades de fundo e fecho de pasto",
                              6 ~ "Comunidades do cerrado",
                              7 ~ "Extrativistas",
                              8 ~ "Faxinalenses",
                              9 ~ "Geraizeiros",
                              10 ~ "Marisqueiros",
                              11 ~ "Pantaneiros",
                              12 ~ "Pescadores artesanais",
                              13 ~ "Pomeranos",
                              14 ~ "Povos ciganos",
                              15 ~ "Povos de terreiro",
                              16 ~ "Quebradeiras de coco-de-babacu",
                              17 ~ "Retireiros",
                              18 ~ "Ribeirinhos",
                              19 ~ "Seringueiros",
                              20 ~ "Vazanteiros",
                              21 ~ "Outros"
      ),
      escolaridade = remap(parse_int(co_escolaridade),
                           1 ~ "Creche",
                           2 ~ "Pre-escola",
                           3 ~ "Classe alfabetizada",
                           4 ~ "Fundamental 1a a 4a series",
                           5 ~ "Fundamental 5a a 8a series",
                           6 ~ "Fundamental completo",
                           7 ~ "Fundamental especial",
                           8 ~ "Fundamental EJA series iniciais",
                           9 ~ "Fundamental EJA series finais",
                           10 ~ "Ensino medio",
                           11 ~ "Ensino medio especial",
                           12 ~ "Ensino medio EJA",
                           13 ~ "Superior",
                           14 ~ "Alfabetizacao para adultos",
                           15 ~ "Nenhum"
      ),

      # Follow-up date
      data_acompanhamento = as.Date(dt_acompanhamento, format = "%d/%m/%Y"),
      competencia = parse_int(nu_competencia),

      # Anthropometry. Height is in meters in part of 2015-2017 records,
      # convert to centimeters as stated in the dictionary
      peso_kg = parse_num(nu_peso),
      altura_cm = parse_num(nu_altura),
      altura_cm = dplyr::if_else(altura_cm < 3, altura_cm * 100, altura_cm),
      imc = parse_num(ds_imc),
      imc_pre_gestacional = parse_num(ds_imc_pre_gestacional),

      # Nutritional status: children (0-10 years)
      cri_peso_idade = remap(peso_x_idade,
                             "Muito baixo peso para a idade" ~ "Muito baixo peso para a idade",
                             "Baixo peso para a idade" ~ "Baixo peso para a idade",
                             "Peso adequado para idade" ~ "Peso adequado para a idade",
                             "Peso elevado para a idade" ~ "Peso elevado para a idade"
      ),
      cri_peso_altura = remap(peso_x_altura,
                              "Magreza acentuada" ~ "Magreza acentuada",
                              "Magreza" ~ "Magreza",
                              "Peso Adequado ou Eutrofico" ~ "Eutrofia",
                              "Risco de sobrepeso" ~ "Risco de sobrepeso",
                              "Sobrepeso" ~ "Sobrepeso",
                              "Obesidade" ~ "Obesidade"
      ),
      cri_altura_idade = remap_estatura(cri_altura_x_idade),
      cri_imc_idade = remap_imc_idade(cri_imc_x_idade),

      # Nutritional status: adolescents (10-19 years)
      ado_altura_idade = remap_estatura(ado_altura_x_idade),
      ado_imc_idade = remap_imc_idade(ado_imc_x_idade),

      # Nutritional status: adults, older adults and pregnant women
      # (pregnant classification is only available until 2021)
      estado_nutri_adulto = remap(co_estado_nutri_adulto,
                                  "Baixo peso" ~ "Baixo peso",
                                  "Adequado ou eutrófico" ~ "Eutrofia",
                                  "Sobrepeso" ~ "Sobrepeso",
                                  "Obesidade Grau I" ~ "Obesidade grau I",
                                  "Obesidade Grau II" ~ "Obesidade grau II",
                                  "Obesidade Grau III" ~ "Obesidade grau III"
      ),
      estado_nutri_idoso = remap(co_estado_nutri_idoso,
                                 "Baixo peso" ~ "Baixo peso",
                                 "Adequado ou eutrófico" ~ "Eutrofia",
                                 "Sobrepeso" ~ "Sobrepeso"
      ),
      estado_nutri_gestante = remap(co_estado_nutri_imc_semgest,
                                    "Baixo peso" ~ "Baixo peso",
                                    "Adequado ou eutrófico" ~ "Eutrofia",
                                    "Sobrepeso" ~ "Sobrepeso",
                                    "Obesidade" ~ "Obesidade"
      ),

      sistema_origem = remap(parse_int(co_sistema_origem_acomp),
                             1 ~ "SISVAN WEB",
                             2 ~ "AUXILIO BRASIL",
                             4 ~ "E-SUS AB"
      ),
      .keep = "none"
    )
}


#' Stream one SISVAN zip and write it as harmonized parquet parts
#'
#' @param zip_file Path to a sisvan_estado_nutricional_<year>.zip file.
#' @param out_dir Root of the parquet dataset; parts go to out_dir/ano=<year>/.
#' @param chunk_size Number of lines read per chunk.
#' @return Number of rows written (invisibly).
compile_sisvan_zip <- function(zip_file, out_dir, chunk_size = 2e6) {
  year <- stringr::str_extract(basename(zip_file), "\\d{4}")
  year_dir <- file.path(out_dir, paste0("ano=", year))
  # write to a temporary folder, so an interrupted year is not taken as done
  tmp_dir <- file.path(out_dir, paste0("_tmp_ano=", year))
  unlink(tmp_dir, recursive = TRUE)
  dir.create(tmp_dir, recursive = TRUE)

  # unzip -p streams the csv without extracting it to disk. The connection must
  # be opened here, otherwise each readLines() restarts from the first line
  con <- pipe(paste("unzip -p", shQuote(path.expand(zip_file))),
              open = "r", encoding = "latin1")
  on.exit(close(con))
  readLines(con, n = 1) # header

  part <- 0
  n_rows <- 0
  repeat {
    lines <- readLines(con, n = chunk_size)
    if (length(lines) == 0) break
    part <- part + 1

    chunk <- data.table::fread(
      text = lines, sep = ";", header = FALSE, colClasses = "character",
      col.names = sisvan_raw_names, na.strings = ""
    ) |>
      recode_sisvan()

    arrow::write_parquet(
      chunk, file.path(tmp_dir, sprintf("part-%03d.parquet", part)),
      compression = "zstd"
    )
    n_rows <- n_rows + nrow(chunk)
    message(year, ": ", format(n_rows, big.mark = ",", scientific = FALSE), " rows")
  }
  unlink(year_dir, recursive = TRUE)
  file.rename(tmp_dir, year_dir)
  invisible(n_rows)
}
