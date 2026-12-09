"""LabCidades: Dengue ES, casos (InfoDengue e SINAN) - 3 tarefas DockerOperator.

Coleta (Bronze), pre-processamento (Silver) e Gold de casos semanais. A comparacao
com as buscas do Google Trends fica no painel_dengue, etapa posterior, que le a Gold
publicada aqui.

A base nao declara servico, volume ou variavel propria no stack do datalake:
o acesso ao MinIO usa as variaveis MINIO_* que o datalake ja padroniza. A imagem
de coleta nao tem navegador: so HTTP.
"""

import os
from datetime import timedelta

import pendulum
from airflow import DAG
from airflow.providers.docker.operators.docker import DockerOperator

TZ = "America/Sao_Paulo"

# "or" e nao o default de getenv: uma variavel definida como vazia no Compose
# chegaria como "" e viraria um network_mode invalido.
REDE = os.getenv("DENGUE_CASOS_DOCKER_NETWORK") or os.getenv("DOCKER_NETWORK")


def minio_env():
    """Credenciais do MinIO vindas das variaveis ja padronizadas do datalake."""
    return {
        "MINIO_ENDPOINT": os.getenv("MINIO_ENDPOINT", "minio:9000"),
        "MINIO_ACCESS_KEY": os.getenv("MINIO_ACCESS_KEY", ""),
        "MINIO_SECRET_KEY": os.getenv("MINIO_SECRET_KEY", ""),
        "MINIO_BUCKET": os.getenv("MINIO_BUCKET", "airflow"),
        "MINIO_USE_SSL": os.getenv("MINIO_USE_SSL", "false"),
    }


def alertar_falha(contexto):
    """Alerta de falha exigido pela [G-13.1] da governanca do datalake.

    Sempre registra no log uma linha unica e localizavel. Se
    DENGUE_CASOS_ALERTA_EMAIL estiver definida e o Airflow tiver SMTP, tambem
    envia o aviso. A falta de SMTP nunca derruba o callback nem mascara a
    falha original da tarefa.
    """
    instancia = contexto.get("task_instance")
    assunto = "ALERTA_FALHA_BASE_DENGUE_CASOS: %s" % getattr(
        instancia, "task_id", "desconhecida"
    )
    corpo = "dag=base_dengue_casos task=%s run=%s tentativa=%s log=%s" % (
        getattr(instancia, "task_id", "?"),
        contexto.get("run_id"),
        getattr(instancia, "try_number", "?"),
        getattr(instancia, "log_url", ""),
    )
    print(assunto, corpo, flush=True)
    destinatarios = [
        d.strip()
        for d in os.getenv("DENGUE_CASOS_ALERTA_EMAIL", "").split(",")
        if d.strip()
    ]
    if not destinatarios:
        return
    try:
        from airflow.utils.email import send_email

        send_email(to=destinatarios, subject=assunto, html_content=corpo)
    except Exception as erro:
        print("ALERTA_EMAIL_NAO_ENVIADO:", erro, flush=True)


# A configuracao manual e validada dentro dos containers R.
ENV_CASOS = {
    "TZ": TZ,
    "CASOS_RUN_ID": "{{ run_id }}",
    "CASOS_CONFIG_JSON": "{{ (dag_run.conf or {}) | tojson }}",
    # Trava de frescor da Gold: com "true" a execucao falha se a ultima semana com
    # casos estiver mais defasada que o limite (dias); com "false" so avisa no log.
    "CASOS_EXIGIR_FRESCOR": os.getenv("DENGUE_CASOS_EXIGIR_FRESCOR", "false"),
    "CASOS_LIMITE_DEFASAGEM_DIAS": os.getenv("DENGUE_CASOS_LIMITE_DEFASAGEM_DIAS", "28"),
}

DEFAULT_ARGS = {
    # [G-4.1]: o owner e o curador nominal, nao a equipe nem "airflow".
    "owner": "Maycon Ricardo Carneiro Brendler",
    "depends_on_past": False,
    "retries": 0,
    "on_failure_callback": alertar_falha,
}


def tarefa(task_id, etapa, horas):
    return DockerOperator(
        task_id=task_id,
        image="base_dengue_casos-%s:latest" % etapa,
        docker_url="unix://var/run/docker.sock",
        api_version="auto",
        network_mode=REDE,
        mount_tmp_dir=False,
        auto_remove="success",
        environment={**ENV_CASOS, **minio_env()},
        do_xcom_push=False,
        execution_timeout=timedelta(hours=horas),
    )


with DAG(
    dag_id="base_dengue_casos",
    description="Casos de dengue no ES (InfoDengue e SINAN): Bronze, Silver e Gold",
    start_date=pendulum.datetime(2024, 1, 1, tz=TZ),
    # Semanal, segunda-feira as 06:17 no fuso da DAG. Os casos sao semanais e a
    # cada execucao o InfoDengue devolve o historico inteiro (revisado), entao
    # rodar todo dia so multiplicaria copias identicas na Bronze.
    schedule="17 6 * * 1",
    catchup=False,
    max_active_runs=1,
    is_paused_upon_creation=True,
    default_args=DEFAULT_ARGS,
    tags=["labcidades", "infodengue", "sinan", "dengue", "bronze", "silver", "gold"],
) as dag:

    coleta = tarefa("coleta_casos", "coleta", 6)
    pre_processamento = tarefa("pre_processamento_casos", "pre_processamento", 6)
    processamento = tarefa("processamento_casos", "processamento", 6)
    # Reformata a Gold (CSV e XLSX em dataviz/base_dengue_casos/); nao calcula nada.
    exportacao = tarefa("exportacao_casos", "exportacao", 1)

    # Padrao do dag_template do datalake.
    coleta >> pre_processamento >> processamento >> exportacao
