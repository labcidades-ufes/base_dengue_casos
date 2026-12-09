# Testes das funcoes puras das etapas de coleta e Silver (sem rede, sem MinIO).
# Os scripts de etapa executam ao ser carregados; aqui so as definicoes de
# funcao e de constantes sao avaliadas.
raiz <- Sys.getenv("CASOS_TEST_ROOT", "dags/base_dengue_casos")
carregar <- function(arquivo) {
  for (e in parse(file.path(raiz, arquivo), keep.source = FALSE)) {
    if (is.call(e) && as.character(e[[1]]) %in% c("<-", "=") &&
        (is.call(e[[3]]) && identical(e[[3]][[1]], as.name("function")) ||
         is.character(e[[3]])))
      eval(e, globalenv())
  }
}
carregar("pre_processamento/pre_processamento_casos.R")
ok <- function(c, m) { if (!isTRUE(c)) stop("FALHOU: ", m); cat("ok -", m, "\n") }

# Semana epidemiologica (domingo a sabado), conferida com o InfoDengue e a SEM_PRI do SINAN.
s <- semana_epi_data(as.Date(c("2026-11-08", "2026-11-14", "2004-04-08", "2025-12-28", "2026-01-03", "2026-01-04")))
ok(identical(s$ano_epi, c(2026L, 2026L, 2004L, 2025L, 2025L, 2026L)), "ano epidemiologico nas viradas")
ok(identical(s$semana_epi, c(45L, 45L, 14L, 53L, 53L, 1L)), "numero da semana (202645, 142004, 53, 1)")
ok(all(format(s$data_inicio_se, "%u") == "7") && s$data_inicio_se[1] == as.Date("2026-11-08"), "semana comeca no domingo")

csv <- paste(
 "data_iniSE,SE,casos_est,casos_est_min,casos_est_max,casos,p_rt1,p_inc100k,Localidade_id,nivel,id,versao_modelo,municipio_nome,Rt,pop",
 "2026-11-08,202645,59,41,107,35,0.1,17.8,0,1,1,2026-11-17,Vitoria,0.8,331785",
 "2026-11-01,202644,64,60,72,59,0.11,19.3,0,1,2,2026-11-17,Vitoria,0.81,331785",
 "2026-10-18,202642,94,93,98,93,0.94,28.3,0,1,3,2026-11-17,Vitoria,1.27,331785", sep = "\n")
x <- normalizar_infodengue(csv, "3205309", "Vitoria")
ok(nrow(x) == 3 && x$ano_epi[1] == 2026L && x$semana_epi[1] == 45L, "InfoDengue: SE vira ano e semana")
ok(x$casos[2] == 59 && x$incidencia_100k[1] == 17.8 && x$populacao[1] == 331785, "InfoDengue: campos numericos")
q <- qualidade_infodengue(x, "3205309", "Vitoria", "ok", 200L)
ok(q$semanas == 3L && q$semanas_faltantes == 1L && q$nao_domingo == 0L, "InfoDengue: semana faltante detectada")
ok(is.null(normalizar_infodengue("[EE] error_message: x\n", "1", "x")), "InfoDengue: erro da API vira NULL")
ok(is.null(normalizar_infodengue("data_iniSE,SE,casos\n", "1", "x")), "InfoDengue: vazio vira NULL")
rio <- "se,data,casos,casos_estmin,casos_estmax,inc\n202601,1767484800000,5,4,9,1.2\n"
r <- normalizar_infodengue(rio, "3304557", "Rio")
ok(as.character(r$data_inicio_se) == "2026-01-04" && r$casos_est_min == 4 && r$incidencia_100k == 1.2, "InfoDengue: nomes alternativos e data em ms")

# SINAN: provavel = classificacao diferente de 5; em branco e inconclusivo entram.
mun <- data.frame(codigo_ibge = c("3205309", "3205200"), nome = c("Vitoria", "Vila Velha"),
                  cod6 = c("320530", "320520"), stringsAsFactors = FALSE)
d <- data.frame(
  cod6 = c("320530", "320530", "320530", "320530", "320520", "320999", "320530"),
  dt = as.Date(c("2026-11-08", "2026-11-10", "2026-11-12", "2026-11-14", "2026-11-09", "2026-11-09", NA)),
  classi = c("1", "5", NA, "8", "10", "1", "1"), stringsAsFactors = FALSE)
a <- agregar_sinan(d, mun)
v <- a[a$geocodigo == 3205309L, ]
ok(nrow(v) == 1L && v$notificacoes == 4L && v$casos_provaveis == 3L && v$descartados == 1L, "SINAN: descartado fora, branco e inconclusivo dentro")
ok(a$casos_provaveis[a$geocodigo == 3205200L] == 1L, "SINAN: classificacao nova (10) conta como provavel")
ok(!any(a$municipio == "Outro") && sum(a$notificacoes) == 5L, "SINAN: codigo fora da lista e data ausente ficam de fora")
cat("TESTES_FONTES_OK\n")
