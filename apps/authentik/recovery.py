"""Administrator-issued links only. A reset never creates a user or a session."""
from authentik.stages.email.models import EmailStage
from authentik.stages.prompt.models import PromptStage
from authentik.stages.user_write.models import UserWriteStage


def configure_recovery(setup, totp):
    brand = Brand.objects.select_for_update().get(domain="authentik-default")
    prompt = PromptStage.objects.get(name="default-password-change-prompt")
    if (not prompt.validation_policies.filter(name="default-password-change-password-policy").exists()
            or set(prompt.fields.values_list("field_key", "type", "required")) != {
                ("password", "password", True), ("password_repeat", "password", True)}):
        raise RuntimeError("Review password policy or prompt fields")
    write = UserWriteStage.objects.get(name="default-password-change-write",
                                       user_creation_mode="never_create", create_users_group=None)
    if not brand.flow_recovery_id:
        flow = Flow.objects.create(slug="arbor-recovery", name="Arbor account recovery",
                                   title="Set your Arbor password", designation="recovery",
                                   authentication="require_unauthenticated")
        # This verifies a restored token and fails without a pending user.
        # There is no public identification stage to trigger mail delivery.
        verify = EmailStage.objects.create(name="arbor-recovery-verify", use_global_settings=True,
                                           activate_user_on_success=False)
        mfa = AuthenticatorValidateStage.objects.create(name="arbor-recovery-mfa")
        for order, stage in enumerate((verify, mfa, prompt, write), 1):
            FlowStageBinding.objects.create(target=flow, stage=stage, order=order * 10)
        brand.flow_recovery = flow
        brand.save(update_fields=["flow_recovery"])
    flow = Flow.objects.get(pk=brand.flow_recovery_id, slug="arbor-recovery",
                            designation="recovery", authentication="require_unauthenticated")
    verify = EmailStage.objects.get(name="arbor-recovery-verify", use_global_settings=True,
                                    activate_user_on_success=False)
    mfa = AuthenticatorValidateStage.objects.get(name="arbor-recovery-mfa")
    if stages(flow) != [verify.name, mfa.name, prompt.name, write.name]:
        raise RuntimeError("Review custom recovery stages")
    enforce_factor(mfa, setup, totp)
    return flow
