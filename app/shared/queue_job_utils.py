import logging
import time

from app.inference.configs.queue_config import Tier, \
    VIP_QUEUE_MAX_LOAD, FREE_QUEUE_MAX_LOAD, Queue, RISK_SUMMARY_JOB_TTL_SECONDS, ANOMALY_DETECT_JOB_TTL_SECONDS
from app.inference.models.prediction_model import PredictionResult
from app.inference.models.queue_job_model import QueueJob
from app.inference.models.risk_summary_model import RiskSummaryResponse

logger = logging.getLogger(__name__)


def is_job_expired(job: QueueJob, queue_name: Queue) -> bool:
    ttl_seconds = (
        RISK_SUMMARY_JOB_TTL_SECONDS
        if queue_name in (Queue.RISK_SUMMARY_VIP_QUEUE, Queue.RISK_SUMMARY_FREE_QUEUE)
        else ANOMALY_DETECT_JOB_TTL_SECONDS
    )

    return time.time() - job.created_at > ttl_seconds

def build_job_result(job: QueueJob, result: PredictionResult | RiskSummaryResponse) -> dict:
    return {
        "job": job.model_dump(mode="json"),
        "result": result.model_dump(mode="json"),
        "completed_at": time.time()
     }

def get_queue_limit(tier: Tier) -> int:
    if tier == Tier.VIP:
        return VIP_QUEUE_MAX_LOAD

    return FREE_QUEUE_MAX_LOAD

