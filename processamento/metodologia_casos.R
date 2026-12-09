# ============================================================
# BASE DENGUE CASOS - GOLD DE CASOS SEMANAIS
#
# Funcoes puras (sem MinIO), testadas em tests/test_casos.R.
#
# Regras:
#   - Semana epidemiologica de domingo a sabado; a semana 1 contem 4 de janeiro.
#   - Casos por municipio e semana: InfoDengue de 2011 em diante; SINAN
#     (notificacoes) em 2021, ano em que o InfoDengue vem vazio na fonte, e nas
#     semanas sem linha do InfoDengue em anos que o SINAN cobre.
#   - Semana com falha de envio na fonte fica sem dado (NA), nunca zero.
# A associacao com as buscas do Google Trends nao faz parte desta base: fica em
# base_dengue_trends (etapa de associacao), que le a Gold publicada aqui.
# ============================================================

GC_METODO <- "casos_semanal_v1"
GC_ANO_SINAN_PREFERENCIAL <- 2021L
GC_ESTADO_GEOCODIGO <- 32L
GC_ESTADO_NOME <- "Espirito Santo"

gc_inicio_ano_epi <- function(ano) {
  j4 <- as.Date(sprintf("%d-01-04", as.integer(ano)))
  j4 - as.integer(format(j4, "%w"))
}

gc_semana_epi <- function(d) {
  ano <- as.integer(format(d, "%Y"))
  ano_epi <- ifelse(d >= gc_inicio_ano_epi(ano + 1L), ano + 1L,
             ifelse(d >= gc_inicio_ano_epi(ano), ano, ano - 1L))
  inicio <- gc_inicio_ano_epi(ano_epi)
  se <- as.integer(floor(as.numeric(d - inicio) / 7)) + 1L
  data.frame(ano_epi = as.integer(ano_epi), semana_epi = se,
             data_inicio_se = inicio + 7L * (se - 1L))
}


# infod: geocodigo, municipio, data_inicio_se, casos
# sinan: geocodigo, municipio, data_inicio_se, notificacoes, casos_provaveis, ano_arquivo
gc_casos_municipais <- function(infod, sinan, ano_sinan = GC_ANO_SINAN_PREFERENCIAL) {
  infod$data_inicio_se <- as.Date(infod$data_inicio_se)
  sinan$data_inicio_se <- as.Date(sinan$data_inicio_se)
  anos_sinan <- sort(unique(as.integer(sinan$ano_arquivo)))
  nomes <- rbind(infod[, c("geocodigo", "municipio")], sinan[, c("geocodigo", "municipio")])
  nomes <- nomes[!duplicated(nomes$geocodigo), ]
  nomes <- nomes[order(nomes$geocodigo), ]
  datas <- c(infod$data_inicio_se, sinan$data_inicio_se)
  semanas <- seq(min(datas), max(datas), by = 7)
  grade <- data.frame(
    geocodigo = rep(nomes$geocodigo, each = length(semanas)),
    data_inicio_se = rep(semanas, times = nrow(nomes)))
  grade$municipio <- nomes$municipio[match(grade$geocodigo, nomes$geocodigo)]
  ep <- gc_semana_epi(grade$data_inicio_se)
  grade$ano_epi <- ep$ano_epi
  grade$semana_epi <- ep$semana_epi
  chave <- function(d) paste(d$geocodigo, as.integer(d$data_inicio_se))
  ki <- match(chave(grade), chave(infod))
  ks <- match(chave(grade), chave(sinan))
  grade$casos_infodengue <- infod$casos[ki]
  cobre <- grade$ano_epi %in% anos_sinan
  grade$casos_sinan_notificacoes <- ifelse(cobre, ifelse(is.na(ks), 0, sinan$notificacoes[ks]), NA)
  grade$casos_sinan_provaveis <- ifelse(cobre, ifelse(is.na(ks), 0, sinan$casos_provaveis[ks]), NA)
  # Semana dentro do periodo do InfoDengue em que mais da metade dos municipios nao
  # tem linha: lacuna da fonte, nao ausencia de casos. Nao se completa com zero do
  # SINAN (cujos arquivos recentes sao incompletos); a semana fica sem dado.
  dentro <- grade$data_inicio_se >= min(infod$data_inicio_se) & grade$data_inicio_se <= max(infod$data_inicio_se)
  falta <- tapply(is.na(grade$casos_infodengue), as.integer(grade$data_inicio_se), mean)
  lacuna <- dentro & grade$ano_epi != ano_sinan &
    as.numeric(falta[as.character(as.integer(grade$data_inicio_se))]) > 0.5
  usa_sinan <- cobre & !lacuna & (grade$ano_epi == ano_sinan | is.na(grade$casos_infodengue))
  grade$fonte_casos <- ifelse(usa_sinan, "sinan",
                       ifelse(!is.na(grade$casos_infodengue), "infodengue", NA_character_))
  grade$casos <- ifelse(usa_sinan, grade$casos_sinan_notificacoes,
                 ifelse(!is.na(grade$casos_infodengue), grade$casos_infodengue, NA))
  grade <- grade[order(grade$geocodigo, grade$data_inicio_se), ]
  rownames(grade) <- NULL
  grade[, c("geocodigo", "municipio", "data_inicio_se", "ano_epi", "semana_epi",
            "casos", "fonte_casos", "casos_infodengue",
            "casos_sinan_notificacoes", "casos_sinan_provaveis")]
}

gc_soma_ou_na <- function(x) if (all(is.na(x))) NA_real_ else sum(x, na.rm = TRUE)


gc_casos_estado <- function(mun) {
  sem <- split(mun, mun$data_inicio_se)
  linhas <- lapply(sem, function(d) {
    fontes <- unique(stats::na.omit(d$fonte_casos))
    data.frame(
      geocodigo = GC_ESTADO_GEOCODIGO, municipio = GC_ESTADO_NOME,
      data_inicio_se = d$data_inicio_se[1], ano_epi = d$ano_epi[1], semana_epi = d$semana_epi[1],
      casos = gc_soma_ou_na(d$casos),
      fonte_casos = if (!length(fontes)) NA_character_ else if (length(fontes) == 1L) fontes else "misto",
      casos_infodengue = gc_soma_ou_na(d$casos_infodengue),
      casos_sinan_notificacoes = gc_soma_ou_na(d$casos_sinan_notificacoes),
      casos_sinan_provaveis = gc_soma_ou_na(d$casos_sinan_provaveis),
      municipios_com_dado = sum(!is.na(d$casos)), stringsAsFactors = FALSE)
  })
  out <- do.call(rbind, linhas)
  rownames(out) <- NULL
  out
}

# Fase descritiva da curva de casos, por serie semanal contigua e ordenada.
gc_fases <- function(casos, janela = 26L) {
  n <- length(casos)
  if (!n) return(character())
  s <- as.numeric(stats::filter(casos, rep(1 / 3, 3), sides = 2))
  m <- vapply(seq_len(n), function(i) {
    v <- s[max(1L, i - janela):min(n, i + janela)]
    if (all(is.na(v))) NA_real_ else max(v, na.rm = TRUE)
  }, numeric(1))
  anterior <- c(NA_real_, s[-n])
  rel <- s / m
  fase <- ifelse(is.na(s) | is.na(m), NA_character_,
          ifelse(m == 0 | rel < 0.2, "baixa",
          ifelse(rel >= 0.9, "pico",
          ifelse(!is.na(anterior) & s > anterior, "subida", "queda"))))
  fase
}


# ---- Lacunas da fonte de casos ------------------------------------------------
# Uma queda de mais de 90% de uma semana para a outra, a partir de um nivel estadual
# relevante, que dura algumas semanas e volta, nao e comportamento de epidemia: e falha
# de envio das notificacoes a fonte. Essas semanas ficam sem dado (NA, fonte
# "lacuna_infodengue"); o valor original do InfoDengue continua em casos_infodengue.
# Nao se completa com o SINAN, que tem outra escala.
GC_LACUNA_RAZAO <- 0.10
GC_LACUNA_BASE_MIN <- 200
GC_LACUNA_SEMANAS_REF <- 4L

gc_lacunas_fonte <- function(est) {
  est <- est[order(est$data_inicio_se), ]
  x <- est$casos; n <- length(x); marca <- rep(FALSE, n)
  i <- GC_LACUNA_SEMANAS_REF + 1L
  while (i <= n) {
    ref <- mean(x[(i - GC_LACUNA_SEMANAS_REF):(i - 1L)], na.rm = TRUE)
    if (!is.na(x[i]) && is.finite(ref) && ref >= GC_LACUNA_BASE_MIN &&
        isTRUE(est$fonte_casos[i] == "infodengue") && x[i] < GC_LACUNA_RAZAO * ref) {
      j <- i
      while (j <= n && !is.na(x[j]) && x[j] < GC_LACUNA_RAZAO * ref) { marca[j] <- TRUE; j <- j + 1L }
      i <- j
    } else i <- i + 1L
  }
  est$data_inicio_se[marca]
}

gc_aplicar_lacunas <- function(mun, datas) {
  i <- mun$data_inicio_se %in% datas
  mun$casos[i] <- NA_real_
  mun$fonte_casos[i] <- "lacuna_infodengue"
  mun
}


# Trava de frescor: dias entre a ultima semana COM casos no estado e a data de referencia.
# A fonte (InfoDengue/SINAN) tem defasagem normal de algumas semanas; defasagem acima do
# limite indica que a coleta parou de trazer semanas novas. Devolve o balanco; quem chama
# decide se so avisa ou interrompe.
gc_avaliar_defasagem <- function(est, hoje = Sys.Date(), limite_dias = 28L) {
  com_casos <- est$data_inicio_se[!is.na(est$casos)]
  if (!length(com_casos)) return(list(ultima_semana = as.Date(NA), defasagem_dias = NA_integer_,
                                      limite_dias = as.integer(limite_dias), excede = TRUE))
  ultima <- max(com_casos)
  # a semana vai de domingo a sabado: o dado dela so existe completo 6 dias depois do inicio
  defasagem <- as.integer(as.Date(hoje) - (ultima + 6L))
  list(ultima_semana = ultima, defasagem_dias = defasagem,
       limite_dias = as.integer(limite_dias), excede = defasagem > limite_dias)
}
