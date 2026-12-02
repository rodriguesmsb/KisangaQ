
libraries <- c(
  "tidyverse", "lubridate", "read.dbc", "readr"
)

#load and install packages
for(lib in libraries) {
  if (!require(lib, character.only = TRUE)) {
    install.packages(lib, dependencies = TRUE)
    library(lib, character.only = TRUE)
  }
}


#create a function to list dbc files
list_datasus_files <- function(folder_name) {
  dir <- paste0("~/Dados/", folder_name)
  list.files(dir, pattern = "\\.dbc$|\\.zip$", full.names = TRUE)
}


read_datasus_files <- function(folder_name, extension){
  files <- list_datasus_files(folder_name)
  if(extension == "dbc") {
    data_list <- lapply(files, read.dbc)
  } 
  else if(extension == "zip"){
    data_list <- lapply(files, read_csv)
  }
  combined_data <- bind_rows(data_list)
  
  #convert column names to lowercase and remove leading/trailing whitespaces
  combined_data <- combined_data %>%
    rename_with(~ str_squish(tolower(.)))
  return(combined_data)
}


#' Read one DATASUS file, whatever its format
#'
#' All columns are read as character, so codes keep their leading zeros
#' ("09", "0027022") and files from different years can be stacked without
#' type conflicts. Column names are converted to lowercase.
#'
#' @param path Path to a .dbc, .txt (space separated, as exported by TabWin),
#'   .csv or .csv.zip file.
#' @return A tibble with character columns.
read_datasus_file <- function(path) {
  na_values <- c("", "NA")

  if (grepl("\\.dbc$", path, ignore.case = TRUE)) {
    data <- read.dbc::read.dbc(path, as.is = TRUE)
    attr(data, "data_types") <- NULL
    data <- data %>%
      as_tibble() %>%
      mutate(across(everything(), as.character))
  } else if (grepl("\\.txt$", path, ignore.case = TRUE)) {
    data <- read_delim(path, delim = " ", quote = "\"", na = na_values,
                       col_types = cols(.default = col_character()),
                       progress = FALSE)
  } else if (grepl("\\.csv(\\.zip)?$", path, ignore.case = TRUE)) {
    data <- read_csv(path, na = na_values,
                     col_types = cols(.default = col_character()),
                     progress = FALSE)
  } else {
    stop("Unknown file format: ", path)
  }

  data %>%
    rename_with(~ str_squish(tolower(.))) %>%
    mutate(across(everything(), ~ na_if(str_squish(.x), "")))
}






















