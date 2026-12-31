"""Run in the pinned worker with ak shell. Check by default, enable explicitly."""
from os import environ

from django.db import transaction
from authentik.brands.models import Brand
from authentik.flows.models import Flow, FlowStageBinding
from authentik.stages.authenticator_static.models import AuthenticatorStaticStage
from authentik.stages.authenticator_validate.models import AuthenticatorValidateStage
from authentik.stages.authenticator_webauthn.models import AuthenticatorWebAuthnStage
from authentik.stages.identification.models import IdentificationStage


def stages(flow):
    if flow.bindings.filter(enabled=True).exists():
        raise RuntimeError("Review custom flow policies")
    if flow.slug != "default-authentication-flow" and FlowStageBinding.objects.filter(
            target=flow, bindings__enabled=True).exists():
        raise RuntimeError("Review custom stage policies")
    return list(FlowStageBinding.objects.filter(target=flow).order_by("order")
                .values_list("stage__name", flat=True))


@transaction.atomic
def configure():
    brand = Brand.objects.get(domain="authentik-default",
                              flow_authentication__slug="default-authentication-flow",
                              flow_user_settings__slug="default-user-settings-flow")
    login = IdentificationStage.objects.select_for_update().get(
        name="default-authentication-identification", enrollment_flow=None)
    if stages(brand.flow_authentication) != [
        login.name, "default-authentication-password",
        "default-authentication-mfa-validation", "default-authentication-login",
    ]:
        raise RuntimeError("Review the customized password flow")
    flow = Flow.objects.get(slug="arbor-passkey", designation="authentication",
                            authentication="require_unauthenticated")
    validation = AuthenticatorValidateStage.objects.get(
        name="arbor-passkey-validation", device_classes=["webauthn"],
        last_auth_threshold="seconds=0", webauthn_additional_accepted_origins=[],
        not_configured_action="deny", webauthn_user_verification="required")
    if stages(flow) != [validation.name, "default-authentication-login"]:
        raise RuntimeError("Review the Arbor passkey stages")
    if login.passwordless_flow_id not in (None, flow.pk):
        raise RuntimeError("A different passwordless flow is already configured")
    setup = AuthenticatorWebAuthnStage.objects.select_for_update().get(
        name="default-authenticator-webauthn-setup")
    backup = AuthenticatorStaticStage.objects.get(name="default-authenticator-static-setup")
    for stage in (setup, backup):
        if (not stage.configure_flow or stage.configure_flow.authentication != "require_authenticated"
                or stages(stage.configure_flow) != [stage.name]):
            raise RuntimeError("Review the authenticator enrollment flows")
    if environ.get("ARBOR_ENABLE_PASSKEYS") == "1":
        if (setup.resident_key_requirement, setup.user_verification) != ("required", "required"):
            setup.resident_key_requirement = setup.user_verification = "required"
            setup.save(update_fields=["resident_key_requirement", "user_verification"])
        if not login.passwordless_flow_id:
            login.passwordless_flow = flow
            login.save(update_fields=["passwordless_flow"])
    return (login.passwordless_flow_id == flow.pk, setup.resident_key_requirement,
            setup.user_verification)


print("Arbor passkeys (linked, resident key, verification):", configure())
