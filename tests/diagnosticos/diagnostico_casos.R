# Diagnostico: de que fonte vem cada valor de casos nas semanas de 2025 (roda no container).
suppressPackageStartupMessages({ library(DBI); library(duckdb) })
source("/app/minio_compartilhado.R")
s3 <- gt_configurar_minio()
uv <- gt_ler_ultima_versao("gold", s3)$conteudos
tmp <- tempfile(fileext = ".parquet")
writeBin(gt_baixar_objeto(uv[["casos_painel_semanal"]]$arquivo, s3), tmp)
con <- DBI::dbConnect(duckdb::duckdb())
q <- function(sql) print(DBI::dbGetQuery(con, sprintf(sql, tmp)), row.names = FALSE)
cat("== ESTADO por semana (fonte e totais por fonte) ==\n")
q("SELECT data_inicio_se, fonte_casos, casos, casos_infodengue, casos_sinan_notificacoes, municipios_com_dado
   FROM read_parquet('%s') WHERE nivel='estado' AND data_inicio_se BETWEEN DATE '2025-02-09' AND DATE '2025-05-11' ORDER BY 1")
cat("== MUNICIPIOS por semana: quantos com infodengue NA, 0, >0 e fonte ==\n")
q("SELECT data_inicio_se,
      sum(CASE WHEN casos_infodengue IS NULL THEN 1 ELSE 0 END) AS inf_na,
      sum(CASE WHEN casos_infodengue = 0 THEN 1 ELSE 0 END) AS inf_zero,
      sum(CASE WHEN casos_infodengue > 0 THEN 1 ELSE 0 END) AS inf_pos,
      sum(CASE WHEN fonte_casos = 'sinan' THEN 1 ELSE 0 END) AS fonte_sinan
   FROM read_parquet('%s') WHERE nivel='municipio' AND data_inicio_se BETWEEN DATE '2025-02-09' AND DATE '2025-05-11' GROUP BY 1 ORDER BY 1")
cat("== Ultima semana com InfoDengue por municipio (resumo) ==\n")
q("SELECT max(data_inicio_se) AS ultima_semana_infodengue, count(*) AS municipios FROM (
     SELECT geocodigo, max(data_inicio_se) AS data_inicio_se FROM read_parquet('%s')
     WHERE nivel='municipio' AND casos_infodengue IS NOT NULL GROUP BY 1) GROUP BY ALL")
DBI::dbDisconnect(con, shutdown = TRUE)
