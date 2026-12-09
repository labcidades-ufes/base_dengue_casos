# Dicionario de Dados - base_dengue_casos (InfoDengue e SINAN, Espirito Santo)

## 1. Identificacao

| Campo | Informacao |
|---|---|
| Identificador | `base_dengue_casos` |
| Instituicao | LabCidades - UFES |
| Fontes | InfoDengue e SINAN |
| Regiao | Espirito Santo (78 municipios) |
| Orquestrador | Apache Airflow (DAG `base_dengue_casos`) |
| Coleta | HTTP (API do InfoDengue e download dos zips do SINAN); sem navegador |
| Processamento | R e DuckDB |
| Armazenamento | MinIO |
| Camadas | Bronze, Silver e Gold |
| Base irma | `base_dengue_trends` (buscas); a comparacao entre as duas fica no `painel_dengue`, etapa posterior |
| Situacao | Homologacao |
| Historico | A partir de 2011 (mesmo inicio do Trends) |

## 2. Objetivo

Disponibilizar casos de dengue por municipio e semana epidemiologica (domingo a sabado; a
semana 1 contem o dia 4 de janeiro), com a fonte de cada semana explicita. A serie principal e
o InfoDengue; o SINAN valida e cobre as semanas em que o InfoDengue falha.

## 3. Coleta e arquitetura

DAG com tres tarefas DockerOperator: `coleta_casos`, `pre_processamento_casos` e
`processamento_casos`. A configuracao opcional vai em `CASOS_CONFIG_JSON` (chaves `fontes`,
`casos_ano_inicio`, `casos_ano_fim`, `casos_pausa_segundos`, `sinan_ano_inicio`,
`sinan_ano_fim`).

## 4. Bronze e Silver das fontes

As duas fontes seguem o caminho Bronze (arquivo de origem) e Silver (Parquet semanal
por municipio). A semana epidemiologica vai de domingo a sabado; a semana 1 contem o
dia 4 de janeiro. `data_inicio_se` e o domingo que abre a semana.

### 4.1. InfoDengue

Bronze: `bronze/base_dengue_casos/infodengue/ES/execucao=<id>/geocode=<ibge>.csv` (resposta
bruta da API, 78 municipios) e `metadados.json`, gravado por ultimo.

Silver: `silver/base_dengue_casos/infodengue/ES/execucao=<id>/casos_semanais.parquet`.

| Coluna | Tipo | Aceita nulo | Descricao |
|---|---|---|---|
| `geocodigo` | inteiro | nao | Codigo IBGE do municipio, sete digitos |
| `municipio` | texto | nao | Nome do municipio |
| `data_inicio_se` | data | nao | Domingo que abre a semana epidemiologica |
| `se` | inteiro | nao | Semana epidemiologica no formato AAAASS |
| `ano_epi`, `semana_epi` | inteiro | nao | Ano e numero da semana epidemiologica |
| `casos` | decimal | sim | Casos notificados na semana, conforme a fonte |
| `casos_est`, `casos_est_min`, `casos_est_max` | decimal | sim | Estimativa corrigida por atraso de notificacao e seu intervalo |
| `incidencia_100k` | decimal | sim | Incidencia por 100 mil habitantes |
| `rt` | decimal | sim | Numero de reproducao |
| `nivel` | inteiro | sim | Nivel de alerta da fonte |
| `populacao` | decimal | sim | Populacao usada pela fonte |
| `versao_modelo` | texto | sim | Versao do modelo da fonte |
| `execucao`, `coletado_em` | texto | nao | Proveniencia da coleta |

`qualidade_casos.parquet`: por municipio, `status`, `http`, `semanas`, `primeira_semana`,
`ultima_semana`, `semanas_faltantes`, `nao_domingo` e `total_casos`. As semanas
recentes e `casos_est` sao revisadas pela fonte; cada execucao guarda uma versao.

### 4.2. SINAN

Bronze: `bronze/base_dengue_casos/sinan/ES/ano=<AAAA>/execucao=<id>/DENGBR<aa>.csv.zip` (zip
nacional do ano) e `metadados.json` com `bytes`, `md5`, `last_modified` e `etag`. O
arquivo so e baixado de novo quando tamanho ou data de modificacao mudam.

Silver: `silver/base_dengue_casos/sinan/ES/ano=<AAAA>/execucao=<id>/casos_semanais.parquet`.

| Coluna | Tipo | Aceita nulo | Descricao |
|---|---|---|---|
| `geocodigo` | inteiro | nao | Codigo IBGE do municipio de residencia (`ID_MN_RESI` iniciado em 32, chave de seis digitos mapeada ao codigo de sete) |
| `municipio` | texto | nao | Nome do municipio |
| `data_inicio_se` | data | nao | Domingo da semana epidemiologica de `DT_SIN_PRI` (inicio dos sintomas) |
| `ano_epi`, `semana_epi` | inteiro | nao | Ano e numero da semana epidemiologica |
| `notificacoes` | inteiro | nao | Registros da semana |
| `casos_provaveis` | inteiro | nao | Registros com classificacao final diferente de `5` (descartado); em branco e inconclusivo entram |
| `descartados` | inteiro | nao | `notificacoes` menos `casos_provaveis` |
| `ano_arquivo` | inteiro | nao | Ano do arquivo de origem |
| `execucao`, `coletado_em` | texto | nao | Proveniencia da coleta |

A classificacao vem de `CON_CLASSI` (2000 a 2006) ou `CLASSI_FIN` (2007 em diante). O
arquivo e normalizado para UTF-8 antes da leitura, por causa de bytes nulos e
codificacoes mistas nos anos antigos. `qualidade_casos.parquet` registra
`linhas_arquivo`, `linhas_residentes_es`, `sem_data_sintomas`, `sem_classificacao`,
`descartados`, `codigo_residencia_fora_da_lista`, `casos_provaveis`, `semanas` e
`municipios`. Conferir `descartados` e `municipios` por ano: ha anos sem descartados
e o arquivo de 2020 cobre poucos municipios.

## 5. Gold de casos

Publicada em `gold/base_dengue_casos/casos/ES/execucao=<id>/{casos_semanal, qualidade_casos}.parquet`
com `_SUCCESS.json` gravado por ultimo, e copias planas
`gold/base_dengue_casos/casos_<conteudo>_<AAAAMMDD>.parquet` com `ultima_versao.json` (lido pelo
futuro painel_dengue). Usa a Silver mais recente do InfoDengue e a mais recente de cada ano do SINAN.
Metodologia `casos_semanal_v1`, em `processamento/metodologia_casos.R`.

Regras: casos do InfoDengue de 2011 em diante; SINAN (notificacoes) em 2021 e nas semanas sem
linha do InfoDengue em anos que o SINAN cobre; semana de um ano coberto pelo SINAN sem
notificacao vale zero. Queda de mais de 90% que dura semanas e volta e tratada como lacuna da
fonte: `fonte_casos = lacuna_infodengue`, casos nulos, valor original em `casos_infodengue`.
Datas do SINAN fora de 2000 a hoje sao descartadas (log `GOLD_CASOS_FILTRO`).

### 5.1. casos_semanal.parquet

| Coluna | Tipo | Aceita nulo | Descricao |
|---|---|---|---|
| `nivel` | texto | nao | `estado` ou `municipio` |
| `geocodigo` | inteiro | nao | Codigo IBGE; 32 para o estado |
| `municipio` | texto | nao | Nome do municipio ou do estado |
| `data_inicio_se` | data | nao | Domingo que abre a semana epidemiologica |
| `ano_epi`, `semana_epi` | inteiro | nao | Ano e numero da semana epidemiologica |
| `casos` | decimal | sim | Casos da semana pela fonte escolhida |
| `fonte_casos` | texto | sim | `infodengue`, `sinan`, `misto` (so no estado) ou `lacuna_infodengue` |
| `casos_infodengue` | decimal | sim | Casos do InfoDengue na semana |
| `casos_sinan_notificacoes`, `casos_sinan_provaveis` | decimal | sim | Notificacoes e casos provaveis do SINAN |
| `municipios_com_dado` | inteiro | sim | So no estado: municipios com casos na semana |
| `fase_curva` | texto | sim | `baixa`, `subida`, `pico` ou `queda` (descritiva) |
| `metodologia` | texto | nao | `casos_semanal_v1` |

### 5.2. qualidade_casos.parquet

Uma linha por ano epidemiologico do estado: `ano_epi`, `semanas`, `semanas_com_casos`,
`semanas_lacuna_fonte`, `fonte_predominante`, `casos_estado`, `metodologia`.

## 6. Limitacoes

1. O InfoDengue vem praticamente vazio em 2021 na propria fonte; a base usa o SINAN nesse ano.
2. Os arquivos publicos do SINAN estao incompletos em 2014, 2015, 2020 e a partir de 2022.
3. As semanas recentes do InfoDengue sao revisadas pela fonte; cada execucao guarda uma versao.
4. O SINAN Bronze contem registros individuais de todo o pais; a base nao os publica.
5. Ver `cobertura_dados.md` e `PENDENCIAS.md`.
