# base_dengue_casos

**Estado:** homologação · **Criticidade:** exploratória · **Curador:** Maycon Ricardo Carneiro Brendler (maycon.brendler@edu.ufes.br; designado em 23/09/2026, confirmação formal do gestor do datalake pendente)

Base LabCidades com os **casos de dengue no Espírito Santo por município e semana
epidemiológica**, desde 2011, a partir de duas fontes. A comparação com as buscas do Google será feita
na base [`painel_dengue`](../painel_dengue), que consome a Gold desta base e a da irmã [`base_dengue_trends`](../base_dengue_trends).

| Fonte | O que é | Cobertura |
|---|---|---|
| `infodengue` | Casos semanais por município (API InfoDengue), com estimativa corrigida por atraso | 2011-01-02 em diante |
| `sinan` | Casos prováveis por município de residência (microdados SINAN, Ministério da Saúde) | 2011 em diante |

```text
base_dengue_casos/
├── base_dengue_casos.py
├── coleta/               # Dockerfile (leve, sem navegador) + coleta_casos.R
├── pre_processamento/    # Dockerfile + pre_processamento_casos.R
├── processamento/        # Dockerfile + gold_casos.R, metodologia_casos.R
├── exportacao/           # Dockerfile + exportacao.R: Gold -> CSV e XLSX em dataviz/base_dengue_casos/
├── controle/             # acesso MinIO e municipios_ibge.csv (78 municípios)
├── docs/                 # dicionário, cobertura e pendências
├── tests/                # regressões e diagnósticos
└── metadados.yml
```

Três `DockerOperator` em sequência: **coleta_casos → pre_processamento_casos →
processamento_casos** (imagens `base_dengue_casos-coleta`, `-pre_processamento`,
`-processamento`, derivadas de `utils-r_duckdb:4.6.1-1`). Só HTTP: nenhum navegador, segredo ou
volume próprio; o MinIO usa as variáveis `MINIO_*`.

## Organização no MinIO (bucket `airflow`)

```text
bronze/base_dengue_casos/infodengue/ES/execucao=<id>/{geocode=<ibge>.csv, metadados.json}
bronze/base_dengue_casos/sinan/ES/ano=<AAAA>/execucao=<id>/{DENGBR<aa>.csv.zip, metadados.json}
silver/base_dengue_casos/infodengue/ES/execucao=<id>/{casos_semanais, qualidade_casos}.parquet
silver/base_dengue_casos/sinan/ES/ano=<AAAA>/execucao=<id>/{casos_semanais, qualidade_casos}.parquet
gold/base_dengue_casos/casos/ES/execucao=<id>/{casos_semanal, qualidade_casos}.parquet + _SUCCESS.json
```

Silver e Gold também têm cópia plana (G-6.3) com `ultima_versao.json`; é por ele que o
`painel_dengue` encontra o `casos_semanal` mais recente. O SINAN só é baixado de novo quando tamanho ou
data de modificação mudam no servidor.

## Execução

`schedule="17 6 * * 1"` (segunda-feira, 06:17, `America/Sao_Paulo`), sem `catchup`, uma execução
por vez. Os casos são semanais e cada execução do InfoDengue devolve o histórico revisado, então
não há ganho em rodar todo dia. Sem configuração, coleta o InfoDengue completo e o SINAN só dos
anos cujo arquivo mudou. Disparo manual aceita, em `dag_run.conf`:

| Chave | Efeito |
|---|---|
| `fontes` | Lista entre `infodengue` e `sinan`; padrão: as duas |
| `casos_ano_inicio`, `casos_ano_fim`, `casos_pausa_segundos` | Período e pausa do InfoDengue |
| `sinan_ano_inicio`, `sinan_ano_fim` | Anos do SINAN (padrão: 2011 até o ano corrente) |

## Regras dos casos

- **InfoDengue** é a série principal. A Silver normaliza a semana epidemiológica e preserva casos
  notificados e estimados.
- **SINAN** filtra residentes no ES (`ID_MN_RESI` começa em `32`), usa a semana de `DT_SIN_PRI` e
  conta como provável todo caso com classificação final diferente de `5`.
- **Gold** (`casos_semanal_v1`): InfoDengue por padrão; SINAN (notificações) em 2021, quando o
  InfoDengue vem praticamente vazio na fonte, e nas semanas sem linha do InfoDengue em anos que o
  SINAN cobre. Quedas de mais de 90% que duram semanas e voltam viram `lacuna_infodengue`, sem
  dado, nunca zero. A coluna `fonte_casos` diz de onde vem cada semana.
- Semana epidemiológica de domingo a sábado; a semana 1 contém o dia 4 de janeiro.

## Trava de frescor

A Gold registra `GATE_FRESCOR_CASOS` (última semana com casos no estado e defasagem em dias, contada
a partir do fim da semana epidemiológica). Acima de `DENGUE_CASOS_LIMITE_DEFASAGEM_DIAS` (padrão 28)
imprime `ALERTA_FRESCOR_CASOS`; com `DENGUE_CASOS_EXIGIR_FRESCOR=true` a execução falha.

## Instalação no datalake

Repositório próprio, registrado como submódulo em `dags/base_dengue_casos`. Contexto de build na
raiz do datalake:

```sh
docker build --build-arg BASE_IMAGE=utils-r_duckdb:4.6.1-1 -t base_dengue_casos-coleta:latest -f dags/base_dengue_casos/coleta/Dockerfile .
docker build --build-arg BASE_IMAGE=utils-r_duckdb:4.6.1-1 -t base_dengue_casos-pre_processamento:latest -f dags/base_dengue_casos/pre_processamento/Dockerfile .
docker build --build-arg BASE_IMAGE=utils-r_duckdb:4.6.1-1 -t base_dengue_casos-processamento:latest -f dags/base_dengue_casos/processamento/Dockerfile .
```

`controle/` é copiado para as três imagens. Variáveis opcionais: `DENGUE_CASOS_DOCKER_NETWORK`
(ou `DOCKER_NETWORK`) e `DENGUE_CASOS_ALERTA_EMAIL`. A falha de qualquer tarefa registra
`ALERTA_FALHA_BASE_DENGUE_CASOS`. A DAG entra pausada.

## Documentação

- [Dicionário](docs/dicionario.md)
- [Cobertura e lacunas dos casos](docs/cobertura_dados.md)
- [Pendências e decisões](docs/PENDENCIAS.md)
- [Ficha da base](metadados.yml)
