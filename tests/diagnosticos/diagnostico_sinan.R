# SINAN: datas invalidas e totais por ano. Roda no container com MINIO_*.
suppressPackageStartupMessages({ library(DBI); library(duckdb) })
source("/app/minio_compartilhado.R")
s3 <- gt_configurar_minio()
o <- do.call(aws.s3::get_bucket, c(s3, list(prefix = "silver/base_dengue_casos/sinan/ES/", max = Inf)))
l <- data.frame(chave = vapply(o, function(x) as.character(x$Key), ""), mod = vapply(o, function(x) as.character(x$LastModified), ""), stringsAsFactors = FALSE)
l <- l[endsWith(l$chave, "/casos_semanais.parquet"), ]
l$ano <- sub(".*/ano=([0-9]{4})/.*", "\\1", l$chave)
con <- DBI::dbConnect(duckdb::duckdb())
dados <- list()
for (a in sort(unique(l$ano))) {
  e <- l[l$ano == a, ]; e <- e[order(e$mod, decreasing = TRUE), ][1, ]
  tmp <- tempfile(fileext = ".parquet"); writeBin(gt_baixar_objeto(e$chave, s3), tmp)
  d <- DBI::dbGetQuery(con, sprintf("SELECT * FROM read_parquet('%s')", tmp)); d$ano_arquivo <- as.integer(a); dados[[a]] <- d
}
x <- do.call(rbind, lapply(dados, function(d) d[, c("geocodigo", "data_inicio_se", "ano_epi", "semana_epi", "notificacoes", "casos_provaveis", "ano_arquivo")]))
x$data_inicio_se <- as.Date(x$data_inicio_se)
cat("Linhas:", nrow(x), "| arquivos (anos):", length(dados), "\n")
inv <- is.na(x$data_inicio_se) | x$data_inicio_se < as.Date("2000-01-01") | x$data_inicio_se > Sys.Date() + 14
cat("\n== Datas invalidas por ano do arquivo ==\n")
if (any(inv)) {
  r <- aggregate(cbind(linhas = 1, notificacoes = notificacoes) ~ ano_arquivo, data = x[inv, ], FUN = sum)
  r$data_min <- as.character(tapply(x$data_inicio_se[inv], x$ano_arquivo[inv], min)[as.character(r$ano_arquivo)])
  r$data_max <- as.character(tapply(x$data_inicio_se[inv], x$ano_arquivo[inv], max)[as.character(r$ano_arquivo)])
  print(r, row.names = FALSE)
  cat("\nExemplos:\n"); print(utils::head(x[inv, ], 12), row.names = FALSE)
  cat("\nAno epidemiologico das invalidas:\n"); print(table(x$ano_epi[inv], useNA = "ifany"))
} else cat("nenhuma\n")
cat("\n== Notificacoes e casos provaveis por ano epidemiologico (so datas validas) ==\n")
v <- x[!inv, ]
t <- aggregate(cbind(notificacoes, casos_provaveis) ~ ano_epi, data = v[v$ano_epi >= 2015, ], FUN = sum)
print(t, row.names = FALSE)
cat("\nLinhas com ano_epi diferente do ano do arquivo (validas):", sum(v$ano_epi != v$ano_arquivo), "de", nrow(v), "\n")
cat("DIAG_SINAN_OK\n")
DBI::dbDisconnect(con, shutdown = TRUE)
