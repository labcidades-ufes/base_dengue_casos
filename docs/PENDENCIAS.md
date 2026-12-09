# Pendências e decisões

## Decisões em aberto

| Item | Situação |
|---|---|
| Separação de bases | Decidido em 08/12/2026: casos reais passam para esta base, com DAG e repositório próprios. Dados copiados para os novos prefixos; os antigos ficam até confirmação |
| Agendamento | Semanal (segunda, 06:17) em vez do diário da base antiga, porque os casos são semanais |
| Início da base | 2011-01-01, igual ao do Trends (decisão de 01/12/2026) |
| Série oficial de casos | InfoDengue como série principal e SINAN como validação, com SINAN (notificações) em 2021, ano em que o InfoDengue vem praticamente vazio (144 casos no ES contra 15.535 notificações) |
| Lacunas do InfoDengue | 2021 zerado na fonte; semanas de 02/03 a 20/04/2025 tratadas como lacuna (`lacuna_infodengue`) |
| Retenção | Proposta: InfoDengue com as 12 execuções mais recentes e a última de cada mês; SINAN com a versão mais recente de cada ano e as anteriores por 24 meses. Aguarda aprovação do gestor; sem exclusão automática |
| Arquivos incompletos do SINAN | Públicos incompletos em 2014, 2015, 2020 e a partir de 2022; causa a investigar |

## Admissão no datalake

1. Curador, contato e destinatário de alerta a definir.
2. Bronze preserva CSV e zip de origem (desvio de G-6.3 a aceitar).
3. SINAN Bronze contém registro individual de todo o país: classificar como pessoal até parecer do Encarregado e declarar o critério de agregação da Silver (G-10.1, G-10.2).
4. Termos de uso e citação do InfoDengue e do SINAN a conferir.
5. Repositório próprio e registro como submódulo.

## Depois da entrega

- [ ] Trocar `controle/minio_compartilhado.R` pelas funções do `utils.R` do datalake.
- [ ] Consumir a Silver de `base_municipios_brasil` no lugar de `municipios_ibge.csv`.

## Comparação InfoDengue × SINAN (24/11/2026)

Totais anuais no ES. InfoDengue: casos; SINAN: notificações e casos prováveis.

| Ano | InfoDengue | SINAN notificações | SINAN prováveis | Municípios SINAN |
|---|---|---|---|---|
| 2010 | 42.291 | 42.193 | 26.358 | 75 |
| 2011 | 55.271 | 55.093 | 38.779 | 77 |
| 2012 | 24.392 | 23.979 | 12.425 | 76 |
| 2013 | 84.089 | 83.276 | 68.840 | 77 |
| 2014 | 25.336 | 15.246 | 15.238 | 71 |
| 2015 | 45.911 | 36.301 | 36.035 | 76 |
| 2016 | 53.868 | 53.092 | 41.626 | 78 |
| 2017 | 12.234 | 12.179 | 6.809 | 76 |
| 2018 | 17.707 | 17.507 | 10.482 | 78 |
| 2019 | 81.621 | 80.825 | 64.590 | 78 |
| 2020 | 46.612 | 7.544 | 7.294 | 31 |
| 2021 | 144 | 15.535 | 8.793 | 76 |
| 2022 | 21.583 | 11.185 | 11.185 | 73 |
| 2023 | 192.209 | 136.925 | 136.925 | 78 |
| 2024 | 256.943 | 138.123 | 138.123 | 78 |
| 2025 | 74.826 | 34.075 | 34.075 | 78 |
| 2026 | 50.433 | 20.570 | 20.570 | 77 |

Os arquivos públicos do SINAN estão incompletos em 2014, 2015, 2020 e a partir de 2022; causa a investigar.

