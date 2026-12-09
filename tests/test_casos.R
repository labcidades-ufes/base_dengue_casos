# Regressoes da Gold de casos (sem MinIO). Rodar com Rscript tests/test_casos.R
caminho <- Sys.getenv("CASOS_TEST_PROC", "processamento")
source(file.path(caminho, "metodologia_casos.R"))
ok <- function(cond, msg) if (!isTRUE(cond)) stop("FALHOU: ", msg, call. = FALSE)

# Semana epidemiologica: 2021-01-03 abre a SE 1 de 2021; 2010-01-03 abre a SE 1 de 2010.
ep <- gc_semana_epi(as.Date(c("2021-01-03", "2010-01-03", "2020-12-27", "2025-12-28")))
ok(all(ep$ano_epi == c(2021, 2010, 2020, 2025)), "ano epidemiologico")
ok(all(ep$semana_epi == c(1, 1, 53, 53)), "semana epidemiologica")

# Casos: InfoDengue, SINAN em 2021 e SINAN nas semanas sem InfoDengue.
sem <- seq(as.Date("2020-12-06"), by = 7, length.out = 12)  # cruza 2020 e 2021
infod <- data.frame(geocodigo = 3205309L, municipio = "Vitoria", data_inicio_se = sem, casos = 5)
sinan <- data.frame(geocodigo = 3205309L, municipio = "Vitoria",
                    data_inicio_se = as.Date(c("2021-01-10", "2021-01-17")),
                    notificacoes = c(40L, 60L), casos_provaveis = c(30L, 50L), ano_arquivo = 2021L)
m <- gc_casos_municipais(infod, sinan)
ok(all(m$fonte_casos[m$ano_epi == 2020] == "infodengue"), "2020 vem do InfoDengue")
ok(all(m$fonte_casos[m$ano_epi == 2021] == "sinan"), "2021 vem do SINAN")
ok(m$casos[m$data_inicio_se == as.Date("2021-01-10")] == 40, "notificacoes SINAN")
ok(m$casos[m$data_inicio_se == as.Date("2021-01-24")] == 0, "semana sem notificacao SINAN em 2021 vale zero")
ok(all(m$casos[m$ano_epi == 2020] == 5), "valor InfoDengue preservado")

# Lacuna do InfoDengue: semana sem linha na maioria dos municipios fica sem dado, nao zero.
sem3 <- seq(as.Date("2020-03-01"), by = 7, length.out = 6)
infL <- rbind(data.frame(geocodigo = 3205309L, municipio = "Vitoria", data_inicio_se = sem3[-3], casos = 10),
              data.frame(geocodigo = 3200102L, municipio = "Afonso Claudio", data_inicio_se = sem3[-3], casos = 4))
sinL <- data.frame(geocodigo = 3205309L, municipio = "Vitoria", data_inicio_se = sem3[3],
                   notificacoes = 1L, casos_provaveis = 1L, ano_arquivo = 2020L)
mL <- gc_casos_municipais(infL, sinL)
ok(all(is.na(mL$casos[mL$data_inicio_se == sem3[3]])), "semana com lacuna sistemica fica sem dado")
ok(all(mL$casos[mL$data_inicio_se == sem3[2]] %in% c(10, 4)), "semanas com dado seguem o InfoDengue")

# Lacuna da fonte: queda de mais de 90% que dura semanas e volta fica sem dado.
sg <- seq(as.Date("2025-01-05"), by = 7, length.out = 12)
vals <- c(900, 950, 980, 940, 30, 20, 25, 18, 700, 650, 600, 560)
infG <- data.frame(geocodigo = 3205309L, municipio = "Vitoria", data_inicio_se = sg, casos = vals)
sinG <- data.frame(geocodigo = 3205309L, municipio = "Vitoria", data_inicio_se = sg[1],
                   notificacoes = 1L, casos_provaveis = 1L, ano_arquivo = 2025L)
mG <- gc_casos_municipais(infG, sinG)
lac <- gc_lacunas_fonte(gc_casos_estado(mG))
ok(identical(lac, sg[5:8]), "lacuna detecta as quatro semanas de queda")
mG2 <- gc_aplicar_lacunas(mG, lac)
ok(all(is.na(mG2$casos[5:8])) && all(mG2$fonte_casos[5:8] == "lacuna_infodengue"), "lacuna vira sem dado")
ok(all(mG2$casos_infodengue[5:8] == c(30, 20, 25, 18)), "valor original preservado")
ok(length(gc_lacunas_fonte(gc_casos_estado(gc_casos_municipais(transform(infG, casos = c(900, 800, 600, 400, 250, 150, 90, 60, 40, 30, 20, 10)), sinG)))) == 0,
   "declinio gradual de epidemia nao e lacuna")

# Estado soma municipios e acusa fonte mista.
infod2 <- rbind(infod, transform(infod, geocodigo = 3200102L, municipio = "Afonso Claudio", casos = 3))
sinan2 <- sinan
m2 <- gc_casos_municipais(infod2, sinan2)
e <- gc_casos_estado(m2)
ok(e$casos[e$data_inicio_se == as.Date("2020-12-06")] == 8, "soma estadual")
ok(all(e$municipios_com_dado[e$ano_epi == 2020] == 2L), "municipios com dado")
ok(e$fonte_casos[e$data_inicio_se == as.Date("2021-01-10")] == "sinan", "fonte estadual em 2021")

# Fases: onda unica.
onda <- c(0, 0, 1, 3, 8, 20, 40, 60, 40, 20, 8, 3, 1, 0, 0)
f <- gc_fases(onda)
ok(f[8] == "pico", "pico no topo")
ok(f[5] == "subida" && f[11] == "queda", "subida e queda")
ok(f[1] == "baixa" || is.na(f[1]), "base baixa")

# Trava de frescor: a semana de domingo a sabado so fecha 6 dias depois do inicio.
est_f <- data.frame(data_inicio_se = as.Date("2026-11-01") + 7 * (0:3), casos = c(5, 4, 3, NA))
f1 <- gc_avaliar_defasagem(est_f, hoje = as.Date("2026-12-09"), limite_dias = 28L)
ok(f1$ultima_semana == as.Date("2026-11-15") && f1$defasagem_dias == 18L && !f1$excede, "frescor dentro do limite")
f2 <- gc_avaliar_defasagem(est_f, hoje = as.Date("2027-01-15"), limite_dias = 28L)
ok(f2$defasagem_dias == 55L && f2$excede, "frescor acima do limite")
ok(gc_avaliar_defasagem(data.frame(data_inicio_se = as.Date("2026-11-01"), casos = NA_real_))$excede, "sem casos excede")

cat("TESTES_CASOS_OK\n")
