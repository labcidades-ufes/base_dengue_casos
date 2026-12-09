# ============================================================
# BASE DENGUE CASOS - PROCESSAMENTO: GOLD DE CASOS SEMANAIS
#
# Entrada (MinIO):
#   silver/base_dengue_casos/infodengue/ES/execucao=<id>/casos_semanais.parquet   (mais recente)
#   silver/base_dengue_casos/sinan/ES/ano=<AAAA>/execucao=<id>/casos_semanais.parquet (mais recente por ano)
#
# Saida:
#   gold/base_dengue_casos/casos/ES/execucao=<id>/
#     casos_semanal.parquet     estado e municipios: casos, fonte, fase da curva
#     qualidade_casos.parquet   resumo por ano epidemiologico do estado
#     _SUCCESS.json             manifesto, gravado por ultimo
#   gold/base_dengue_casos/casos_<conteudo>_<AAAAMMDD>.parquet  copias planas (G-6.3)
#                                                               + ultima_versao.json
#
# Metodologia e regras: /app/metodologia_casos.R
# A associacao com as buscas do Google Trends fica no painel_dengue (etapa posterior), que le
# casos_semanal pelo ultima_versao.json desta base.
# ============================================================

options(warn = 1)

suppressPackageStartupMessages({
  library(DBI)
  library(duckdb)
})
source("/app/minio_compartilhado.R")
source("/app/metodologia_casos.R")

run_id <- substr(gsub("[^A-Za-z0-9._-]", "_", Sys.getenv("CASOS_RUN_ID", "")), 1L, 120L)
if (!nzchar(run_id)) stop("CASOS_RUN_ID nao informado.")

s3 <- gt_configurar_minio()
con <- DBI::dbConnect(duckdb::duckdb())
on.exit(try(DBI::dbDisconnect(con, shutdown = TRUE), silent = TRUE), add = TRUE)

destino <- sprintf("gold/%s/casos/ES/execucao=%s/", GT_DOMINIO, run_id)
if (gt_objeto_existe(paste0(destino, "_SUCCESS.json"), s3)) {
  cat("GOLD_CASOS_JA_PUBLICADA: ", destino, "\n", sep = "")
  quit(status = 0)
}

listar_com_data <- function(prefixo) {
  o <- do.call(aws.s3::get_bucket, c(s3, list(prefix = prefixo, max = Inf)))
  if (is.null(o) || identical(o, FALSE) || !length(o))
    return(data.frame(chave = character(), modificado = character(), stringsAsFactors = FALSE))
  data.frame(chave = vapply(o, function(x) as.character(x$Key), character(1)),
             modificado = vapply(o, function(x) as.character(x$LastModified), character(1)),
             stringsAsFactors = FALSE)
}

mais_recente <- function(d) d[order(d$modificado, decreasing = TRUE), , drop = FALSE][1, , drop = FALSE]

ler_parquet <- function(chave) {
  tmp <- tempfile(fileext = ".parquet")
  on.exit(unlink(tmp), add = TRUE)
  writeBin(gt_baixar_objeto(chave, s3), tmp)
  DBI::dbGetQuery(con, sprintf("SELECT * FROM read_parquet('%s')", gsub("'", "''", tmp)))
}

# ---- Entradas ------------------------------------------------------------
inf_obj <- listar_com_data(sprintf("silver/%s/infodengue/ES/", GT_DOMINIO))
inf_obj <- inf_obj[endsWith(inf_obj$chave, "/casos_semanais.parquet"), , drop = FALSE]
sin_obj <- listar_com_data(sprintf("silver/%s/sinan/ES/", GT_DOMINIO))
sin_obj <- sin_obj[endsWith(sin_obj$chave, "/casos_semanais.parquet"), , drop = FALSE]

if (!nrow(inf_obj) && !nrow(sin_obj)) stop("GOLD_CASOS: nenhuma Silver de casos encontrada.")

infod <- data.frame(geocodigo = integer(), municipio = character(), data_inicio_se = as.Date(character()),
                    casos = numeric(), stringsAsFactors = FALSE)
exec_inf <- NA_character_
if (nrow(inf_obj)) {
  e <- mais_recente(inf_obj)
  exec_inf <- sub(".*/execucao=([^/]+)/.*", "\\1", e$chave)
  x <- ler_parquet(e$chave)
  infod <- data.frame(geocodigo = as.integer(x$geocodigo), municipio = as.character(x$municipio),
                      data_inicio_se = as.Date(x$data_inicio_se), casos = as.numeric(x$casos),
                      stringsAsFactors = FALSE)
}

sinan <- data.frame(geocodigo = integer(), municipio = character(), data_inicio_se = as.Date(character()),
                    notificacoes = integer(), casos_provaveis = integer(), ano_arquivo = integer(),
                    stringsAsFactors = FALSE)
exec_sinan <- list()
if (nrow(sin_obj)) {
  sin_obj$ano <- sub(".*/ano=([0-9]{4})/.*", "\\1", sin_obj$chave)
  for (a in sort(unique(sin_obj$ano))) {
    e <- mais_recente(sin_obj[sin_obj$ano == a, , drop = FALSE])
    exec_sinan[[a]] <- sub(".*/execucao=([^/]+)/.*", "\\1", e$chave)
    x <- ler_parquet(e$chave)
    sinan <- rbind(sinan, data.frame(
      geocodigo = as.integer(x$geocodigo), municipio = as.character(x$municipio),
      data_inicio_se = as.Date(x$data_inicio_se), notificacoes = as.integer(x$notificacoes),
      casos_provaveis = as.integer(x$casos_provaveis), ano_arquivo = as.integer(x$ano_arquivo),
      stringsAsFactors = FALSE))
  }
}

referencia <- utils::read.csv("/controle/municipios_ibge.csv", stringsAsFactors = FALSE, fileEncoding = "UTF-8")

cat("GOLD_CASOS_ENTRADAS: infodengue=", exec_inf, " | sinan anos=", length(exec_sinan), "\n", sep = "")

# ---- Recorte: so os municipios do ES e datas plausiveis ----------------------
ref6 <- referencia$codigo_ibge %/% 10L
recortar <- function(d, rotulo) {
  g <- as.integer(d$geocodigo)
  g6 <- ifelse(g > 999999L, g %/% 10L, g)
  data_ok <- !is.na(d$data_inicio_se) & d$data_inicio_se >= as.Date("2000-01-01") &
    d$data_inicio_se <= Sys.Date() + 14
  # Inicio da base em 2011-01-01 (primeira semana epidemiologica: 2011-01-02).
  no_periodo <- !is.na(d$data_inicio_se) & d$data_inicio_se >= as.Date("2011-01-01")
  ok <- g6 %in% ref6 & data_ok & no_periodo
  cat("GOLD_CASOS_FILTRO: ", rotulo, " linhas=", nrow(d), " fora_do_ES=", sum(!(g6 %in% ref6)),
      " geocodigos_fora=", length(unique(g[!(g6 %in% ref6)])), " data_implausivel=", sum(!data_ok),
      " antes_de_2011=", sum(data_ok & !no_periodo), " mantidas=", sum(ok), "\n", sep = "")
  d <- d[ok, , drop = FALSE]
  d$geocodigo <- referencia$codigo_ibge[match(g6[ok], ref6)]
  d
}
infod <- recortar(infod, "infodengue")
sinan <- recortar(sinan, "sinan")

# ---- Calculo ---------------------------------------------------------------
casos_mun <- gc_casos_municipais(infod, sinan)
lacunas <- gc_lacunas_fonte(gc_casos_estado(casos_mun))
cat("GOLD_CASOS_LACUNAS_FONTE: ", length(lacunas), " semanas | ",
    if (length(lacunas)) paste(format(lacunas), collapse = " ") else "nenhuma", "\n", sep = "")
casos_mun <- gc_aplicar_lacunas(casos_mun, lacunas)
casos_est <- gc_casos_estado(casos_mun)
sem_dado <- tapply(is.na(casos_mun$casos), as.integer(casos_mun$data_inicio_se), mean)
sem_dado <- as.Date(as.integer(names(sem_dado)[sem_dado > 0.5 & as.integer(names(sem_dado)) >= as.integer(min(infod$data_inicio_se))]), origin = "1970-01-01")
cat("GOLD_CASOS_SEMANAS_SEM_DADO: ", length(sem_dado), " semanas | ",
    paste(utils::head(format(sem_dado), 12), collapse = " "), if (length(sem_dado) > 12) " ..." else "", "\n", sep = "")

casos_mun$municipios_com_dado <- NA_integer_
semanal <- rbind(cbind(nivel = "estado", casos_est), cbind(nivel = "municipio", casos_mun))
semanal <- semanal[order(semanal$geocodigo, semanal$data_inicio_se), ]
semanal$fase_curva <- NA_character_
for (g in unique(semanal$geocodigo)) {
  i <- which(semanal$geocodigo == g)
  semanal$fase_curva[i] <- gc_fases(semanal$casos[i])
}
semanal$metodologia <- GC_METODO
rownames(semanal) <- NULL
semanal <- semanal[, c("nivel", "geocodigo", "municipio", "data_inicio_se", "ano_epi", "semana_epi",
                       "casos", "fonte_casos", "casos_infodengue", "casos_sinan_notificacoes",
                       "casos_sinan_provaveis", "municipios_com_dado", "fase_curva", "metodologia")]

est <- semanal[semanal$nivel == "estado", , drop = FALSE]
qualidade <- do.call(rbind, lapply(sort(unique(est$ano_epi)), function(a) {
  d <- est[est$ano_epi == a, , drop = FALSE]
  fontes <- table(d$fonte_casos)
  data.frame(ano_epi = a, semanas = nrow(d), semanas_com_casos = sum(!is.na(d$casos)),
             semanas_lacuna_fonte = sum(d$fonte_casos %in% "lacuna_infodengue"),
             fonte_predominante = if (length(fontes)) names(fontes)[which.max(fontes)] else NA_character_,
             casos_estado = gc_soma_ou_na(d$casos), metodologia = GC_METODO, stringsAsFactors = FALSE)
}))

cat("GOLD_CASOS_LINHAS: casos_semanal=", nrow(semanal), " qualidade=", nrow(qualidade), "\n", sep = "")
cat("GOLD_CASOS_PERIODO: ", format(min(est$data_inicio_se)), " a ", format(max(est$data_inicio_se)),
    " | municipios=", length(unique(semanal$geocodigo[semanal$nivel == "municipio"])), "\n", sep = "")

# ---- Trava de frescor -------------------------------------------------------
frescor <- gc_avaliar_defasagem(est, limite_dias = suppressWarnings(
  as.integer(Sys.getenv("CASOS_LIMITE_DEFASAGEM_DIAS", "28"))))
cat("GATE_FRESCOR_CASOS: ultima semana com casos ", format(frescor$ultima_semana),
    " | defasagem ", frescor$defasagem_dias, " dias (limite ", frescor$limite_dias, ")\n", sep = "")
if (isTRUE(frescor$excede)) {
  aviso_frescor <- sprintf("a ultima semana com casos no estado e %s (defasagem de %s dias, limite %d); conferir a coleta do InfoDengue/SINAN.",
                           format(frescor$ultima_semana), frescor$defasagem_dias, frescor$limite_dias)
  if (tolower(Sys.getenv("CASOS_EXIGIR_FRESCOR", "false")) %in% c("true", "1", "yes"))
    stop("GATE_FRESCOR_CASOS: ", aviso_frescor)
  cat("ALERTA_FRESCOR_CASOS: ", aviso_frescor, "\n", sep = "")
}

# ---- Escrita e publicacao ---------------------------------------------------
tmp <- tempfile("gold_casos_"); dir.create(tmp)
gravar <- function(df, nome) {
  caminho <- file.path(tmp, nome)
  DBI::dbWriteTable(con, "t_gold", df, overwrite = TRUE)
  DBI::dbExecute(con, sprintf("COPY t_gold TO '%s' (FORMAT PARQUET)", gsub("'", "''", caminho)))
  DBI::dbRemoveTable(con, "t_gold")
  caminho
}
arquivos <- list(casos_semanal.parquet = semanal, qualidade_casos.parquet = qualidade)
manifesto_arquivos <- list()
itens_planos <- list()
for (nome in names(arquivos)) {
  caminho <- gravar(arquivos[[nome]], nome)
  bytes <- readBin(caminho, "raw", n = file.info(caminho)$size)
  if (!length(bytes)) stop("GOLD_CASOS: arquivo vazio: ", nome)
  ok <- do.call(aws.s3::put_object, c(list(file = caminho, object = paste0(destino, nome)), s3))
  if (!isTRUE(ok)) stop("GOLD_CASOS: falha ao publicar ", nome)
  if (!identical(gt_baixar_objeto(paste0(destino, nome), s3), bytes))
    stop("GOLD_CASOS: conteudo publicado difere do local: ", nome)
  cat("GOLD_CASOS_PUBLICADA_E_VALIDADA: ", nome, "\n", sep = "")
  manifesto_arquivos[[nome]] <- list(linhas = nrow(arquivos[[nome]]), bytes = length(bytes))
  # Copia plana no padrao do datalake (G-6.3): casos_semanal e qualidade_casos.
  conteudo <- sub("[.]parquet$", "", nome)
  chave_plana <- gt_publicar_plano(caminho, "gold", conteudo, s3)
  itens_planos[[conteudo]] <- list(arquivo = chave_plana, origem = paste0(destino, nome),
                                   linhas = nrow(arquivos[[nome]]))
  cat("GOLD_PLANA_PUBLICADA: ", chave_plana, "\n", sep = "")
}

manifesto <- list(
  run_id = run_id, metodologia = GC_METODO, dominio = GT_DOMINIO,
  gerado_em = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
  entradas = list(infodengue_execucao = exec_inf, sinan_execucoes = exec_sinan),
  regras = list(
    ano_sinan_preferencial = GC_ANO_SINAN_PREFERENCIAL,
    semana_epidemiologica = "domingo a sabado; a semana 1 contem 4 de janeiro",
    lacuna_fonte = "queda de mais de 90% que dura semanas e volta fica sem dado, nunca zero"),
  arquivos = manifesto_arquivos)
js <- file.path(tmp, "_SUCCESS.json")
writeLines(jsonlite::toJSON(manifesto, auto_unbox = TRUE, pretty = TRUE, null = "null"), js, useBytes = TRUE)
ok <- do.call(aws.s3::put_object, c(list(file = js, object = paste0(destino, "_SUCCESS.json")), s3))
if (!isTRUE(ok)) stop("GOLD_CASOS: falha ao publicar o manifesto")
gt_registrar_ultima_versao("gold", itens_planos, run_id, s3)
cat("GOLD_CASOS_PUBLICADA: ", destino, "\n", sep = "")
cat("GOLD_CASOS_OK\n")
