# ============================================================
# BASE DENGUE CASOS - ETAPA DE PRE-PROCESSAMENTO (SILVER)
#
# Duas fontes, mesmo script; a fonte so muda o prefixo e as tabelas:
#   infodengue casos_semanais.parquet, qualidade_casos.parquet (por execucao)
#   sinan      casos_semanais.parquet, qualidade_casos.parquet (por ano e execucao)
# Orquestra as fontes de conf$fontes (padrao: as duas), lido de CASOS_CONFIG_JSON,
# e consolida a Silver plana (G-6.3) de cada fonte.
# ============================================================

suppressPackageStartupMessages({
  library(httr)
  library(jsonlite)
})

`%||%` <- function(a, b) if (is.null(a) || !length(a) || is.na(a[1])) b else a
FONTES_CASOS <- c("infodengue", "sinan")

pegar_coluna <- function(d, ...) {
  for (n in c(...)) if (n %in% names(d)) return(d[[n]])
  rep(NA, nrow(d))
}

para_data <- function(x) {
  if (is.numeric(x)) return(as.Date(as.POSIXct(x / 1000, origin = "1970-01-01", tz = "UTC")))
  as.Date(as.character(x))
}

# Semana epidemiologica brasileira (domingo a sabado). A semana 1 e a que contem
# 4 de janeiro, como no calendario do Ministerio da Saude e do InfoDengue.
inicio_ano_epi <- function(ano) {
  j4 <- as.Date(sprintf("%d-01-04", as.integer(ano)))
  j4 - as.integer(format(j4, "%w"))
}

semana_epi_data <- function(d) {
  ano <- as.integer(format(d, "%Y"))
  ano_epi <- ifelse(d >= inicio_ano_epi(ano + 1L), ano + 1L,
             ifelse(d >= inicio_ano_epi(ano), ano, ano - 1L))
  inicio <- inicio_ano_epi(ano_epi)
  se <- as.integer(floor(as.numeric(d - inicio) / 7)) + 1L
  data.frame(ano_epi = as.integer(ano_epi), semana_epi = se,
             data_inicio_se = inicio + 7L * (se - 1L))
}

# Resposta bruta do InfoDengue de um municipio -> tabela Silver. Os nomes das
# colunas variam entre municipios na API, entao cada campo aceita mais de um.
normalizar_infodengue <- function(texto, geocodigo, municipio) {
  d <- utils::read.csv(text = texto, stringsAsFactors = FALSE, check.names = FALSE)
  if (!nrow(d) || any(grepl("^\\[EE\\]", names(d)))) return(NULL)
  se <- as.integer(pegar_coluna(d, "SE", "se"))
  data.frame(
    geocodigo = as.integer(geocodigo), municipio = municipio,
    data_inicio_se = para_data(pegar_coluna(d, "data_iniSE", "data")),
    se = se, ano_epi = se %/% 100L, semana_epi = se %% 100L,
    casos = as.numeric(pegar_coluna(d, "casos")),
    casos_est = as.numeric(pegar_coluna(d, "casos_est")),
    casos_est_min = as.numeric(pegar_coluna(d, "casos_est_min", "casos_estmin")),
    casos_est_max = as.numeric(pegar_coluna(d, "casos_est_max", "casos_estmax")),
    incidencia_100k = as.numeric(pegar_coluna(d, "p_inc100k", "inc")),
    rt = as.numeric(pegar_coluna(d, "Rt", "rt")),
    nivel = as.integer(pegar_coluna(d, "nivel")),
    populacao = as.numeric(pegar_coluna(d, "pop")),
    versao_modelo = as.character(pegar_coluna(d, "versao_modelo")),
    stringsAsFactors = FALSE)
}

qualidade_infodengue <- function(silver, geocodigo, municipio, status, http) {
  if (is.null(silver) || !nrow(silver))
    return(data.frame(geocodigo = as.integer(geocodigo), municipio = municipio,
      status = status, http = http, semanas = 0L, primeira_semana = as.Date(NA),
      ultima_semana = as.Date(NA), semanas_faltantes = NA_integer_, nao_domingo = NA_integer_,
      total_casos = NA_real_, stringsAsFactors = FALSE))
  datas <- sort(silver$data_inicio_se)
  esperadas <- as.integer(round(as.numeric(max(datas) - min(datas)) / 7)) + 1L
  data.frame(geocodigo = as.integer(geocodigo), municipio = municipio, status = status,
    http = http, semanas = length(unique(datas)), primeira_semana = min(datas),
    ultima_semana = max(datas), semanas_faltantes = esperadas - length(unique(datas)),
    nao_domingo = sum(format(datas, "%u") != "7"),
    total_casos = sum(silver$casos, na.rm = TRUE), stringsAsFactors = FALSE)
}

# Registros do SINAN (ja filtrados por residencia no ES) -> casos por municipio
# e semana epidemiologica. Caso provavel = classificacao final diferente de 5
# (descartado); em branco e inconclusivo entram.
agregar_sinan <- function(d, mun) {
  d$provavel <- is.na(d$classi) | d$classi != "5"
  se <- semana_epi_data(d$dt)
  d <- cbind(d, se)
  ok <- !is.na(d$dt) & d$cod6 %in% mun$cod6
  d <- d[ok, , drop = FALSE]
  if (!nrow(d)) return(data.frame())
  chave <- paste(d$cod6, d$data_inicio_se, d$ano_epi, d$semana_epi, sep = "|")
  g <- data.frame(chave = unique(chave), stringsAsFactors = FALSE)
  g$notificacoes <- as.integer(tapply(rep(1L, nrow(d)), chave, sum)[g$chave])
  g$casos_provaveis <- as.integer(tapply(as.integer(d$provavel), chave, sum)[g$chave])
  p <- do.call(rbind, strsplit(g$chave, "|", fixed = TRUE))
  out <- data.frame(cod6 = p[, 1], data_inicio_se = as.Date(p[, 2]),
    ano_epi = as.integer(p[, 3]), semana_epi = as.integer(p[, 4]),
    notificacoes = g$notificacoes, casos_provaveis = g$casos_provaveis,
    stringsAsFactors = FALSE)
  out$descartados <- out$notificacoes - out$casos_provaveis
  out <- out[order(out$cod6, out$data_inicio_se), ]
  m <- match(out$cod6, mun$cod6)
  out$geocodigo <- as.integer(mun$codigo_ibge[m]); out$municipio <- mun$nome[m]
  out[, c("geocodigo", "municipio", "data_inicio_se", "ano_epi", "semana_epi",
          "notificacoes", "casos_provaveis", "descartados")]
}

gravar_parquet <- function(df, caminho) {
  con <- DBI::dbConnect(duckdb::duckdb())
  on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)
  duckdb::duckdb_register(con, "t", df)
  DBI::dbExecute(con, sprintf("COPY t TO '%s' (FORMAT PARQUET)", caminho))
}

publicar_objeto <- function(arquivo, chave, s3) {
  ok <- do.call(aws.s3::put_object, c(list(file = arquivo, object = chave), s3))
  if (!isTRUE(ok)) stop("Falha ao publicar no MinIO: ", chave)
  invisible(chave)
}

silver_infodengue <- function(s3) {
  bronze <- gt_listar_objetos("bronze/base_dengue_casos/infodengue/ES/", s3)
  execs <- sub(".*/execucao=([^/]+)/metadados.json$", "\\1", bronze[endsWith(bronze, "/metadados.json")])
  feitas <- 0L
  for (e in execs) {
    pre_s <- sprintf("silver/base_dengue_casos/infodengue/ES/execucao=%s/", e)
    if (gt_objeto_existe(paste0(pre_s, "casos_semanais.parquet"), s3)) next
    pre_b <- sprintf("bronze/base_dengue_casos/infodengue/ES/execucao=%s/", e)
    meta <- jsonlite::fromJSON(rawToChar(gt_baixar_objeto(paste0(pre_b, "metadados.json"), s3)))
    mun <- meta$municipios
    tabelas <- list(); qual <- list()
    for (i in seq_len(nrow(mun))) {
      txt <- rawToChar(gt_baixar_objeto(sprintf("%sgeocode=%s.csv", pre_b, mun$geocodigo[i]), s3))
      Encoding(txt) <- "UTF-8"
      s <- tryCatch(normalizar_infodengue(txt, mun$geocodigo[i], mun$municipio[i]), error = function(e) NULL)
      qual[[i]] <- qualidade_infodengue(s, mun$geocodigo[i], mun$municipio[i],
                                        if (is.null(s)) "sem_registros" else "ok", mun$http[i])
      if (!is.null(s)) tabelas[[length(tabelas) + 1L]] <- s
    }
    silver <- do.call(rbind, tabelas); silver$execucao <- e; silver$coletado_em <- meta$coletado_em
    qualidade <- do.call(rbind, qual); qualidade$execucao <- e
    tmp <- tempfile("sv_"); dir.create(tmp)
    gravar_parquet(silver, file.path(tmp, "casos_semanais.parquet"))
    gravar_parquet(qualidade, file.path(tmp, "qualidade_casos.parquet"))
    publicar_objeto(file.path(tmp, "qualidade_casos.parquet"), paste0(pre_s, "qualidade_casos.parquet"), s3)
    publicar_objeto(file.path(tmp, "casos_semanais.parquet"), paste0(pre_s, "casos_semanais.parquet"), s3)
    cat(sprintf("INFODENGUE_SILVER: %s | %d municipios | %d linhas | %s a %s\n", e,
        length(unique(silver$geocodigo)), nrow(silver), min(silver$data_inicio_se), max(silver$data_inicio_se)))
    feitas <- feitas + 1L
  }
  cat("INFODENGUE_SILVER_CONCLUIDO: novas=", feitas, "\n", sep = "")
}

# Le o csv nacional do ano com DuckDB e devolve so o que importa: residentes no
# ES (ID_MN_RESI comecando em 32), data de inicio dos sintomas e classificacao.
ler_sinan_ano <- function(csv) {
  con <- DBI::dbConnect(duckdb::duckdb())
  on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)
  # arquivos antigos misturam bytes nulos e codificacoes: normaliza para UTF-8 antes de ler
  csv_u8 <- paste0(csv, ".utf8")
  on.exit(unlink(csv_u8), add = TRUE)
  if (system(sprintf("tr -d '\\000' < %s | iconv -f latin1 -t utf-8 > %s", shQuote(csv), shQuote(csv_u8))) != 0L)
    stop("Falha ao normalizar a codificacao de ", basename(csv))
  fonte <- sprintf("read_csv('%s', all_varchar=true, ignore_errors=true, encoding='utf-8')", csv_u8)
  nomes <- names(DBI::dbGetQuery(con, paste("SELECT * FROM", fonte, "LIMIT 0")))
  campo <- intersect(c("CLASSI_FIN", "CON_CLASSI"), nomes)[1]
  faltam <- setdiff(c("ID_MN_RESI", "DT_SIN_PRI"), nomes)
  if (is.na(campo) || length(faltam))
    stop("Layout SINAN inesperado; faltam: ", paste(c(faltam, if (is.na(campo)) "CLASSI_FIN/CON_CLASSI"), collapse = ", "))
  total <- DBI::dbGetQuery(con, paste("SELECT count(*) AS n FROM", fonte))$n
  d <- DBI::dbGetQuery(con, sprintf(paste(
    "SELECT substr(trim(ID_MN_RESI),1,6) AS cod6, TRY_CAST(DT_SIN_PRI AS DATE) AS dt, trim(%s) AS classi",
    "FROM %s WHERE substr(trim(ID_MN_RESI),1,2) = '32'"), campo, fonte))
  d$classi[d$classi == ""] <- NA
  list(d = d, total = as.numeric(total), campo = campo)
}

silver_sinan <- function(s3) {
  mun <- utils::read.csv("/controle/municipios_ibge.csv", stringsAsFactors = FALSE,
                         fileEncoding = "UTF-8", colClasses = c(codigo_ibge = "character"))
  mun$cod6 <- substr(mun$codigo_ibge, 1, 6)
  bronze <- gt_listar_objetos("bronze/base_dengue_casos/sinan/ES/", s3)
  metas <- bronze[endsWith(bronze, "/metadados.json")]
  feitas <- 0L
  for (k in metas) {
    m <- regmatches(k, regexec("ano=([0-9]+)/execucao=([^/]+)/metadados.json$", k))[[1]]
    ano <- as.integer(m[2]); e <- m[3]
    pre_s <- sprintf("silver/base_dengue_casos/sinan/ES/ano=%d/execucao=%s/", ano, e)
    if (gt_objeto_existe(paste0(pre_s, "casos_semanais.parquet"), s3)) next
    pre_b <- sprintf("bronze/base_dengue_casos/sinan/ES/ano=%d/execucao=%s/", ano, e)
    meta <- jsonlite::fromJSON(rawToChar(gt_baixar_objeto(k, s3)))
    tmp <- tempfile("sn_"); dir.create(tmp)
    zip <- file.path(tmp, meta$arquivo)
    aws.s3::save_object(paste0(pre_b, meta$arquivo), file = zip, bucket = s3$bucket,
      base_url = s3$base_url, region = s3$region, use_https = s3$use_https,
      url_style = s3$url_style, check_region = s3$check_region)
    csv <- utils::unzip(zip, exdir = tmp)[1]
    r <- ler_sinan_ano(csv)
    semana <- agregar_sinan(r$d, mun)
    semana$ano_arquivo <- ano; semana$execucao <- e; semana$coletado_em <- meta$coletado_em
    qual <- data.frame(ano_arquivo = ano, execucao = e, campo_classificacao = r$campo,
      linhas_arquivo = r$total, linhas_residentes_es = nrow(r$d),
      sem_data_sintomas = sum(is.na(r$d$dt)),
      sem_classificacao = sum(is.na(r$d$classi)),
      descartados = sum(!is.na(r$d$classi) & r$d$classi == "5"),
      codigo_residencia_fora_da_lista = sum(!r$d$cod6 %in% mun$cod6),
      casos_provaveis = sum(semana$casos_provaveis), semanas = length(unique(semana$data_inicio_se)),
      municipios = length(unique(semana$geocodigo)), stringsAsFactors = FALSE)
    gravar_parquet(semana, file.path(tmp, "casos_semanais.parquet"))
    gravar_parquet(qual, file.path(tmp, "qualidade_casos.parquet"))
    publicar_objeto(file.path(tmp, "qualidade_casos.parquet"), paste0(pre_s, "qualidade_casos.parquet"), s3)
    publicar_objeto(file.path(tmp, "casos_semanais.parquet"), paste0(pre_s, "casos_semanais.parquet"), s3)
    cat(sprintf("SINAN_SILVER: %d | %s | residentes ES: %d | provaveis: %d | municipios: %d\n",
        ano, e, nrow(r$d), qual$casos_provaveis, qual$municipios))
    unlink(tmp, recursive = TRUE)
    feitas <- feitas + 1L
  }
  cat("SINAN_SILVER_CONCLUIDO: novos=", feitas, "\n", sep = "")
}

# Consolidacao plana da Silver (datalake G-6.3): um arquivo por conteudo,
# silver/base_dengue_casos/<fonte>_<conteudo>_<AAAAMMDD>.parquet, com a referencia
# explicita em silver/base_dengue_casos/ultima_versao.json. As pastas janela=, ano= e
# execucao= seguem como area de trabalho; a consolidacao so reune, por grupo, a
# execucao mais recente e nao altera nenhum valor. Se nada mudou desde a ultima
# consolidacao (mesma assinatura), nao republica.
silver_plana <- function(fonte, s3) {
  cfg <- switch(fonte,
    infodengue = list(prefixo = "silver/base_dengue_casos/infodengue/ES/", grupo = NA_character_,
                      arquivos = c("casos_semanais", "qualidade_casos"), origem = FALSE),
    sinan = list(prefixo = "silver/base_dengue_casos/sinan/ES/", grupo = "ano",
                 arquivos = c("casos_semanais", "qualidade_casos"), origem = FALSE),
    stop("Fonte desconhecida: ", fonte))
  o <- do.call(aws.s3::get_bucket, c(s3, list(prefix = cfg$prefixo, max = Inf)))
  if (is.null(o) || identical(o, FALSE) || !length(o)) {
    cat("SILVER_PLANA_SEM_ENTRADA: ", fonte, "\n", sep = ""); return(invisible(NULL))
  }
  lista <- data.frame(chave = vapply(o, function(x) as.character(x$Key), character(1)),
                      modificado = vapply(o, function(x) as.character(x$LastModified), character(1)),
                      stringsAsFactors = FALSE)
  anterior <- gt_ler_ultima_versao("silver", s3)$conteudos
  itens <- list()
  for (arq in cfg$arquivos) {
    conteudo <- paste0(fonte, "_", arq)
    d <- lista[endsWith(lista$chave, paste0("/", arq, ".parquet")), , drop = FALSE]
    d$exec <- sub(".*/execucao=([^/]+)/.*", "\\1", d$chave)
    d$grupo <- if (is.na(cfg$grupo)) "unico" else sub(paste0(".*/", cfg$grupo, "=([^/]+)/.*"), "\\1", d$chave)
    d <- d[grepl("/execucao=", d$chave), , drop = FALSE]
    if (!nrow(d)) { cat("SILVER_PLANA_SEM_ENTRADA: ", conteudo, "\n", sep = ""); next }
    d <- d[order(d$modificado, decreasing = TRUE), , drop = FALSE]
    d <- d[!duplicated(d$grupo), , drop = FALSE]
    d <- d[order(d$grupo), , drop = FALSE]
    assinatura <- unname(tools::md5sum({
      f <- tempfile(); writeLines(paste(d$chave, d$modificado), f); f }))
    if (identical(anterior[[conteudo]]$assinatura, assinatura)) {
      cat("SILVER_PLANA_SEM_MUDANCA: ", conteudo, "\n", sep = ""); next
    }
    tmpd <- tempfile("silver_plana_"); dir.create(tmpd)
    arqs <- character(nrow(d))
    for (i in seq_len(nrow(d))) {
      arqs[i] <- file.path(tmpd, sprintf("%06d@%s@%s.parquet", i, d$grupo[i], d$exec[i]))
      writeBin(gt_baixar_objeto(d$chave[i], s3), arqs[i])
    }
    lista_sql <- paste(sprintf("'%s'", gsub("'", "''", arqs)), collapse = ", ")
    saida <- file.path(tmpd, "consolidado.parquet")
    con <- DBI::dbConnect(duckdb::duckdb())
    sql <- if (cfg$origem) sprintf(paste0(
      "SELECT * EXCLUDE (filename), ",
      "regexp_extract(filename, '[0-9]+@([^@]*)@([^@]*)[.]parquet$', 1) AS %s_origem, ",
      "regexp_extract(filename, '[0-9]+@([^@]*)@([^@]*)[.]parquet$', 2) AS execucao_origem ",
      "FROM read_parquet([%s], union_by_name = true, filename = true)"), cfg$grupo, lista_sql) else
      sprintf("SELECT * FROM read_parquet([%s], union_by_name = true)", lista_sql)
    linhas <- tryCatch({
      DBI::dbExecute(con, sprintf("COPY (%s) TO '%s' (FORMAT PARQUET, COMPRESSION ZSTD)", sql, saida))
      DBI::dbGetQuery(con, sprintf("SELECT count(*) AS n FROM read_parquet('%s')", saida))$n
    }, finally = DBI::dbDisconnect(con, shutdown = TRUE))
    chave_plana <- gt_publicar_plano(saida, "silver", conteudo, s3)
    itens[[conteudo]] <- list(arquivo = chave_plana, linhas = as.numeric(linhas),
                              grupos = nrow(d), assinatura = assinatura)
    cat("SILVER_PLANA_PUBLICADA: ", chave_plana, " | linhas: ", linhas, " | grupos: ", nrow(d), "\n", sep = "")
    unlink(tmpd, recursive = TRUE)
  }
  if (length(itens)) gt_registrar_ultima_versao("silver", itens, fonte, s3)
  invisible(NULL)
}

CHAVES_CONF <- c("fontes", "casos_ano_inicio", "casos_ano_fim", "casos_pausa_segundos",
                 "sinan_ano_inicio", "sinan_ano_fim")

orquestrar_silver <- function() {
  source("/app/minio_compartilhado.R")
  s3 <- gt_configurar_minio()
  conf <- tryCatch(jsonlite::fromJSON(Sys.getenv("CASOS_CONFIG_JSON", "{}"), simplifyVector = FALSE),
                   error = function(e) stop("CASOS_CONFIG_JSON invalido."))
  if (!is.list(conf) || length(setdiff(names(conf), CHAVES_CONF))) stop("Parametros inesperados na configuracao.")
  fontes <- as.character(unlist(conf$fontes %||% FONTES_CASOS))
  stopifnot(length(fontes) >= 1L, all(fontes %in% FONTES_CASOS))
  erros <- character()
  for (f in fontes) {
    cat("\n===== FONTE: ", f, " =====\n", sep = "")
    r <- tryCatch({
      if (f == "infodengue") silver_infodengue(s3) else silver_sinan(s3)
      silver_plana(f, s3)
      NULL
    }, error = function(e) conditionMessage(e))
    if (!is.null(r)) { erros <- c(erros, paste0(f, ": ", r)); cat("FONTE_FALHOU: ", f, " | ", r, "\n", sep = "") }
  }
  if (length(erros)) stop("Fontes com falha: ", paste(erros, collapse = " || "))
  cat("\nPRE_PROCESSAMENTO_CASOS_OK: ", paste(fontes, collapse = ", "), "\n", sep = "")
}

if (sys.nframe() == 0L && !identical(Sys.getenv("CASOS_NAO_EXECUTAR"), "true")) orquestrar_silver()
