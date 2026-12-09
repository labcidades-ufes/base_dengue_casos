# Consulta a API do InfoDengue para alguns municipios e anos (mesmos parametros da coleta).
suppressPackageStartupMessages(library(httr))
mun <- c(Vitoria = 3205309, `Vila Velha` = 3205200, Serra = 3205002, Cariacica = 3201308)
res <- list()
for (m in names(mun)) for (a in 2019:2023) {
  r <- tryCatch(GET("https://info.dengue.mat.br/api/alertcity", timeout(60),
        query = list(geocode = mun[[m]], disease = "dengue", format = "csv", ew_start = 1, ew_end = 53, ey_start = a, ey_end = a)),
        error = function(e) NULL)
  if (is.null(r)) { res[[length(res) + 1]] <- data.frame(municipio = m, ano = a, http = NA, linhas = NA, casos = NA); next }
  d <- tryCatch(utils::read.csv(text = content(r, "text", encoding = "UTF-8"), stringsAsFactors = FALSE), error = function(e) NULL)
  res[[length(res) + 1]] <- data.frame(municipio = m, ano = a, http = status_code(r), linhas = if (is.null(d)) NA else nrow(d),
    casos = if (is.null(d) || !"casos" %in% names(d)) NA else sum(d$casos, na.rm = TRUE))
  Sys.sleep(1)
}
print(do.call(rbind, res), row.names = FALSE)
cat("DIAG_INFODENGUE_OK\n")
