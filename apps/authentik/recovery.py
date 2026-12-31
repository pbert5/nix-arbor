"""Admin-issued single-use links. No public identification or signup stage."""
from os import environ

from django.db import transaction
from authentik.brands.models import Brand
from authentik.flows.models import Flow, FlowStageBinding
from authentik.stages.authenticator_validate.models import AuthenticatorValidateStage
from authentik.stages.email.models import EmailStage
from authentik.stages.prompt.models import PromptStage
from authentik.stages.user_write.models import UserWriteStage


@transaction.atomic
def configure():
    brand = Brand.objects.select_for_update().get(domain="authentik-default")
    if brand.flow_recovery_id:
        raise RuntimeError("Review the existing recovery flow")
    # The stock email stage verifies the restored token's pending user.
    # Without an admin-issued link there is no pending user and it rejects.
    flow = Flow.objects.create(slug="arbor-recovery", name="Arbor account recovery",
                               title="Set your Arbor password", designation="recovery",
                               authentication="require_unauthenticated")
    verify = EmailStage.objects.create(name="arbor-recovery-verify", use_global_settings=True,
                                       activate_user_on_success=False)
    mfa = AuthenticatorValidateStage.objects.create(
        name="arbor-recovery-mfa",
        not_configured_action="skip", last_auth_threshold="seconds=0",
        webauthn_user_verification="required")
    prompt = PromptStage.objects.get(name="default-password-change-prompt")
    if not prompt.validation_policies.filter(name="default-password-change-password-policy").exists():
        raise RuntimeError("Review password policy")
    write = UserWriteStage.objects.get(name="default-password-change-write",
                                       user_creation_mode="never_create")
    for order, stage in enumerate((verify, mfa, prompt, write), 1):
        FlowStageBinding.objects.create(target=flow, stage=stage, order=order * 10)
    brand.flow_recovery = flow
    brand.save(update_fields=["flow_recovery"])
    if environ.get("ARBOR_ENABLE_RECOVERY") != "1":
        transaction.set_rollback(True)
        return "dry run rolled back"
    return "admin recovery links enabled"


print("Arbor recovery:", configure())
