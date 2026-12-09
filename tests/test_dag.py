"""Valida com o Airflow/provider reais da imagem instalada, sem disparar a DAG."""
import json
import os
from pathlib import Path
from types import SimpleNamespace

from airflow.models import DagBag
from airflow.providers.docker.operators.docker import DockerOperator

root = Path(os.environ.get("CASOS_TEST_ROOT", "/candidate"))
bag = DagBag(dag_folder=str(root), include_examples=False, safe_mode=False)
assert not bag.import_errors, bag.import_errors
dag = bag.dags["base_dengue_casos"]
ids = ["coleta_casos", "pre_processamento_casos", "processamento_casos"]
assert set(dag.task_ids) == set(ids)
assert all(isinstance(t, DockerOperator) for t in dag.tasks)
# A base nao pode exigir nada do datalake: sem volume e sem variavel propria
# de caminho. So MINIO_*, que o datalake ja padroniza.
for task in dag.tasks:
    assert not getattr(task, "mounts", None), task.task_id
    assert task.environment["MINIO_BUCKET"]
assert dag.get_task(ids[0]).downstream_task_ids == {ids[1]}
assert dag.get_task(ids[1]).downstream_task_ids == {ids[2]}
assert dag.get_task(ids[2]).downstream_task_ids == set()
assert dag.max_active_runs == 1 and not dag.catchup
assert dag.get_task(ids[0]).image == "base_dengue_casos-coleta:latest"
assert dag.get_task(ids[2]).image == "base_dengue_casos-processamento:latest"
conf = {"fontes": ["infodengue"], "casos_ano_inicio": 2020}
for task in dag.tasks:
    task.render_template_fields({"run_id": "manual__teste", "dag_run": SimpleNamespace(conf=conf)})
    assert json.loads(task.environment["CASOS_CONFIG_JSON"]) == conf
    assert task.environment["CASOS_RUN_ID"] == "manual__teste"
resumo = getattr(dag.timetable, "summary", None) or getattr(dag, "schedule_interval", None)
assert resumo == "17 6 * * 1", resumo
assert "Sao_Paulo" in str(dag.timezone), dag.timezone
# [G-4.1]: curador nominal no owner. [G-13.1]: alerta de falha configurado.
for task in dag.tasks:
    assert task.owner not in ("airflow", "labcidades", ""), task.owner
    assert task.on_failure_callback, task.task_id
dag = DagBag(dag_folder=str(root), include_examples=False, safe_mode=False).dags["base_dengue_casos"]
for task in dag.tasks:
    task.render_template_fields({"run_id": "manual__teste", "dag_run": SimpleNamespace(conf=None)})
    assert task.environment["CASOS_CONFIG_JSON"] == "{}"
print("TESTES_DAG_AIRFLOW_OK")
