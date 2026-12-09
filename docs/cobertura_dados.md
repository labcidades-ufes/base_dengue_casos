# Cobertura dos dados de casos: o que existe, desde quando e onde há lacunas

Levantamento de 25/11/2026 sobre os dados publicados. Os scripts estão em `tests/diagnosticos/`.

## 1. Casos

**InfoDengue em 2021.** A API do InfoDengue devolve as 52 semanas, mas com casos praticamente
zerados: em 25/11/2026, Vitória 14, Vila Velha 8 e Serra 8 casos no ano (contra 11.291,
3.828 e 4.534 em 2020). A SESA-ES registra 15.230 casos suspeitos em 2021, queda de 67% sobre
os 46.352 de 2020 ([boletim final de 2021](https://www.es.gov.br/Noticia/sesa-divulga-ultimo-boletim-epidemiologico-de-2021)).
Portanto o zero do InfoDengue é falha de ingestão da fonte, não epidemiologia. Em 2021 a
base usa as notificações do SINAN: 15.535 no ES, a 2% do total da SESA. Se a queda de 2021 se deveu à
pandemia, isso não consta nas fontes consultadas e não é afirmado aqui.

**InfoDengue em 02/03 a 20/04/2025.** O total do ES cai de 2.176 para 45 casos por semana e
volta a 955 em 27/04, com 65 ou mais municípios zerados, enquanto o SINAN fica estável.
Tratado como lacuna da fonte: as semanas ficam sem dado (`fonte_casos = lacuna_infodengue`),
com o valor original preservado em `casos_infodengue`.

**SINAN incompleto nos anos recentes.** Notificações do SINAN por ano epidemiológico contra
a soma semanal do InfoDengue: 2017, 2018 e 2019 batem (12.179, 17.507 e 80.825 contra 12.234, 17.707 e
81.621); em 2020 o SINAN tem 7.544 contra 46.612; em 2022, 11.185 contra 21.583; em 2023,
136.925 contra 192.209; em 2024, 138.123 contra 256.943; em 2025, 34.075 contra 74.826. A
tabela completa está em `PENDENCIAS.md`. Os arquivos do SINAN de 2020 e de 2022 em diante servem só como validação.

**Datas inválidas no SINAN.** Das 48.255 linhas de `casos_semanais`, 904 (931 notificações,
cerca de 0,2% do total) têm `data_inicio_se` fora do intervalo 2000 a hoje e são descartadas
na Gold de casos, com contagem no log (`GOLD_CASOS_FILTRO`). A maioria é erro de digitação
do ano na ficha de notificação, com anos como 3, 200, 1019, 1912, 1920 e 1950 a 1998,
presente em 17 dos 27 arquivos (mais em 2009, 2011 e 2013). Cerca de 30 linhas dos
arquivos de 2000 a 2003 são datas legítimas de dezembro de 1999 (semanas 49 a 52), cortadas pelo
limite de 2000; não afetam nenhuma série usada, que começa em 2010.


## 2. Início em 2011

A base começa em 2011-01-01, mesmo início da base de Trends, para a comparação com as buscas cobrir o mesmo período. Decisão de 01/12/2026; o SINAN de 2000 a 2010 foi apagado do Bronze e da Silver.
