ARG BASE_IMAGE=utils-r_duckdb:4.6.1-1
FROM ${BASE_IMAGE}
WORKDIR /app
# Usa o repositorio e snapshot configurados na imagem original do datalake.
RUN Rscript -e "p <- c('httr','aws.s3','jsonlite','DBI','duckdb'); f <- setdiff(p, rownames(installed.packages())); if (length(f)) install.packages(f); stopifnot(all(p %in% rownames(installed.packages())))"
# A coleta de casos so usa HTTP (API do InfoDengue e arquivos do Ministerio da
# Saude): nao ha navegador nesta imagem.
COPY dags/base_dengue_casos/coleta/coleta_casos.R /app/coleta_casos.R
COPY dags/base_dengue_casos/controle/ /controle/
COPY dags/base_dengue_casos/controle/minio_compartilhado.R /app/minio_compartilhado.R
RUN Rscript -e "for (f in list.files('/app', pattern='[.]R$', full.names=TRUE)) parse(f); for (f in list.files('/controle', pattern='[.]R$', full.names=TRUE)) parse(f)"
CMD ["Rscript", "--vanilla", "/app/coleta_casos.R"]
