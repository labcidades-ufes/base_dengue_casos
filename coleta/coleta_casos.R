# ============================================================
# BASE DENGUE CASOS - ETAPA DE COLETA (BRONZE)
#
# Duas fontes de casos de dengue no ES; a fonte so muda o prefixo e o que se
# guarda na Bronze: bronze/base_dengue_casos/<fonte>/<recorte>/...
#   infodengue casos semanais por municipio (API alertcity), resposta bruta
#   sinan      microdados anuais do Ministerio da Saude, arquivo zip bruto
#
# Orquestra as fontes pedidas em conf$fontes (padrao: as duas), lido de
# CASOS_CONFIG_JSON. Cada fonte e independente: uma falha nao impede a outra, e a
# tarefa termina em erro no final.
# ============================================================

suppressPackageStartupMessages({
  library(httr)
  library(jsonlite)
})

`%||%` <- function(a, b) if (is.null(a) || !length(a) || is.na(a[1])) b else a

FONTES_CASOS <- c("infodengue", "sinan")
URL_INFODENGUE <- "https://info.dengue.mat.br/api/alertcity"
URL_SINAN <- "https://s3.sa-east-1.amazonaws.com/ckan.saude.gov.br/SINAN/Dengue/csv/DENGBR%02d.csv.zip"

publicar_objeto <- function(arquivo, chave, s3) {
  grande <- file.size(arquivo) > 100 * 1024^2
  ok <- do.call(aws.s3::put_object, c(list(file = arquivo, object = chave, multipart = grande), s3))
  if (!isTRUE(ok)) stop("Falha ao publicar no MinIO: ", chave)
  invisible(chave)
}

# --- InfoDengue: resposta bruta por municipio, uma pasta por execucao --------
baixar_infodengue <- function(geocodigo, ano_ini, ano_fim, tentativas = 4L) {
  consulta <- list(geocode = geocodigo, disease = "dengue", format = "csv",
                   ew_start = 1, ew_end = 53, ey_start = ano_ini, ey_end = ano_fim)
  http <- NA_integer_
  for (i in seq_len(tentativas)) {
    r <- tryCatch(httr::GET(URL_INFODENGUE, query = consulta, httr::timeout(120),
      httr::user_agent("LabCidades-UFES base_dengue_casos_casos")), error = function(e) NULL)
    if (!is.null(r)) {
      http <- httr::status_code(r)
      if (http == 200L)
        return(list(ok = TRUE, http = http, texto = httr::content(r, as = "text", encoding = "UTF-8")))
    }
    Sys.sleep(min(60, 5 * 2^(i - 1)))
  }
  list(ok = FALSE, http = http, texto = NULL)
}

coletar_infodengue <- function(s3, run_id, conf) {
  ano_ini <- as.integer(conf$casos_ano_inicio %||% 2011L)
  if (ano_ini < 2011L) stop("casos_ano_inicio anterior a 2011: a base comeca em 2011-01-01")
  ano_fim <- as.integer(conf$casos_ano_fim %||% format(Sys.Date(), "%Y"))
  pausa <- as.numeric(conf$casos_pausa_segundos %||% 1.5)
  mun <- utils::read.csv("/controle/municipios_ibge.csv", stringsAsFactors = FALSE,
                         fileEncoding = "UTF-8", colClasses = c(codigo_ibge = "character"))
  stopifnot(nrow(mun) == 78L, !anyDuplicated(mun$codigo_ibge), all(nchar(mun$codigo_ibge) == 7L))
  prefixo <- paste0("bronze/base_dengue_casos/infodengue/ES/execucao=", run_id, "/")
  if (gt_objeto_existe(paste0(prefixo, "metadados.json"), s3)) {
    cat("INFODENGUE_REUTILIZADA: ", run_id, "\n", sep = ""); return(invisible("reutilizada"))
  }
  tmp <- tempfile("infodengue_"); dir.create(tmp)
  meta <- list(); falhas <- character()
  for (i in seq_len(nrow(mun))) {
    g <- mun$codigo_ibge[i]; nome <- mun$nome[i]
    r <- baixar_infodengue(g, ano_ini, ano_fim)
    if (r$ok) {
      arq <- file.path(tmp, paste0("geocode=", g, ".csv"))
      writeLines(r$texto, arq, useBytes = TRUE)
      publicar_objeto(arq, paste0(prefixo, "geocode=", g, ".csv"), s3)
      meta[[length(meta) + 1L]] <- list(geocodigo = g, municipio = nome, http = r$http,
        bytes = nchar(r$texto, "bytes"), md5 = unname(tools::md5sum(arq)))
    } else falhas <- c(falhas, g)
    cat(sprintf("[infodengue %d/%d] %s (%s): %s\n", i, nrow(mun), nome, g, if (r$ok) "ok" else "falha"), flush = TRUE)
    Sys.sleep(pausa)
  }
  if (length(falhas)) stop("InfoDengue sem resposta para: ", paste(falhas, collapse = ", "))
  # O metadados.json e gravado por ultimo: marca a execucao como completa.
  jsonlite::write_json(list(fonte = URL_INFODENGUE, doenca = "dengue", ano_inicio = ano_ini,
    ano_fim = ano_fim, execucao = run_id, coletado_em = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"),
    municipios = meta), file.path(tmp, "metadados.json"), auto_unbox = TRUE, pretty = TRUE)
  publicar_objeto(file.path(tmp, "metadados.json"), paste0(prefixo, "metadados.json"), s3)
  cat("INFODENGUE_OK: ", length(meta), " municipios\n", sep = "")
  invisible("coletada")
}

# --- SINAN: um zip nacional por ano; baixa de novo so se o arquivo mudou ------
ultima_bronze_sinan <- function(ano, s3) {
  chaves <- gt_listar_objetos(sprintf("bronze/base_dengue_casos/sinan/ES/ano=%d/", ano), s3)
  metas <- chaves[endsWith(chaves, "/metadados.json")]
  if (!length(metas)) return(NULL)
  lidas <- lapply(metas, function(k)
    jsonlite::fromJSON(rawToChar(gt_baixar_objeto(k, s3)), simplifyVector = FALSE))
  lidas[[order(vapply(lidas, function(m) m$coletado_em, character(1)), decreasing = TRUE)[1]]]
}

coletar_sinan <- function(s3, run_id, conf) {
  ano_ini <- as.integer(conf$sinan_ano_inicio %||% 2011L)
  if (ano_ini < 2011L) stop("sinan_ano_inicio anterior a 2011: a base comeca em 2011-01-01")
  ano_fim <- as.integer(conf$sinan_ano_fim %||% format(Sys.Date(), "%Y"))
  novos <- 0L; reutilizados <- 0L; indisponiveis <- integer()
  for (a in ano_ini:ano_fim) {
    url <- sprintf(URL_SINAN, a %% 100)
    h <- tryCatch(httr::HEAD(url, httr::timeout(60)), error = function(e) NULL)
    if (is.null(h) || httr::status_code(h) != 200L) {
      indisponiveis <- c(indisponiveis, a); cat("SINAN_INDISPONIVEL: ", a, "\n", sep = ""); next
    }
    cab <- httr::headers(h)
    tam <- as.numeric(cab[["content-length"]] %||% NA)
    mod <- as.character(cab[["last-modified"]] %||% NA)
    etag <- as.character(cab[["etag"]] %||% NA)
    ant <- ultima_bronze_sinan(a, s3)
    if (!is.null(ant) && identical(as.numeric(ant$bytes), tam) &&
        identical(as.character(ant$last_modified), mod)) {
      reutilizados <- reutilizados + 1L; cat("SINAN_SEM_MUDANCA: ", a, "\n", sep = ""); next
    }
    tmp <- tempfile("sinan_"); dir.create(tmp)
    nome <- sprintf("DENGBR%02d.csv.zip", a %% 100)
    arq <- file.path(tmp, nome)
    r <- httr::GET(url, httr::write_disk(arq, overwrite = TRUE), httr::timeout(3600))
    if (httr::status_code(r) != 200L) stop("Falha ao baixar ", url, " (HTTP ", httr::status_code(r), ")")
    prefixo <- sprintf("bronze/base_dengue_casos/sinan/ES/ano=%d/execucao=%s/", a, run_id)
    publicar_objeto(arq, paste0(prefixo, nome), s3)
    jsonlite::write_json(list(fonte = url, ano = a, arquivo = nome, bytes = file.size(arq),
      md5 = unname(tools::md5sum(arq)), last_modified = mod, etag = etag, execucao = run_id,
      coletado_em = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")),
      file.path(tmp, "metadados.json"), auto_unbox = TRUE, pretty = TRUE)
    publicar_objeto(file.path(tmp, "metadados.json"), paste0(prefixo, "metadados.json"), s3)
    unlink(tmp, recursive = TRUE)
    novos <- novos + 1L; cat("SINAN_COLETADO: ", a, "\n", sep = "")
  }
  cat("SINAN_CONCLUIDO: novos=", novos, "; sem_mudanca=", reutilizados,
      "; indisponiveis=", paste(indisponiveis, collapse = ","), "\n", sep = "")
  invisible(NULL)
}

CHAVES_CONF <- c("fontes", "casos_ano_inicio", "casos_ano_fim", "casos_pausa_segundos",
                 "sinan_ano_inicio", "sinan_ano_fim")

orquestrar_coleta <- function() {
  source("/app/minio_compartilhado.R")
  s3 <- gt_configurar_minio()
  conf <- tryCatch(jsonlite::fromJSON(Sys.getenv("CASOS_CONFIG_JSON", "{}"), simplifyVector = FALSE),
                   error = function(e) stop("CASOS_CONFIG_JSON invalido."))
  if (!is.list(conf) || length(setdiff(names(conf), CHAVES_CONF))) stop("Parametros inesperados na configuracao.")
  fontes <- as.character(unlist(conf$fontes %||% FONTES_CASOS))
  stopifnot(length(fontes) >= 1L, all(fontes %in% FONTES_CASOS))
  run_id <- gsub("[^A-Za-z0-9._=-]", "_", Sys.getenv("CASOS_RUN_ID"))
  if (!nzchar(run_id)) stop("CASOS_RUN_ID nao informado.")
  erros <- character()
  for (f in fontes) {
    cat("\n===== FONTE: ", f, " =====\n", sep = "")
    r <- tryCatch({
      if (f == "infodengue") coletar_infodengue(s3, run_id, conf)
      else coletar_sinan(s3, run_id, conf)
      NULL
    }, error = function(e) conditionMessage(e))
    if (!is.null(r)) { erros <- c(erros, paste0(f, ": ", r)); cat("FONTE_FALHOU: ", f, " | ", r, "\n", sep = "") }
  }
  if (length(erros)) stop("Fontes com falha: ", paste(erros, collapse = " || "))
  cat("\nCOLETA_CASOS_OK: ", paste(fontes, collapse = ", "), "\n", sep = "")
}

if (sys.nframe() == 0L && !identical(Sys.getenv("CASOS_NAO_EXECUTAR"), "true")) orquestrar_coleta()
