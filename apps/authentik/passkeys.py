"""Migrate only the known 2026.11.1 flows, under the bootstrap transaction."""
import ast

from authentik.brands.models import Brand
from authentik.core.models import Provider, Source
from authentik.flows.models import Flow, FlowStageBinding
from authentik.policies.expression.models import ExpressionPolicy
from authentik.stages.authenticator_static.models import AuthenticatorStaticStage
from authentik.stages.authenticator_totp.models import AuthenticatorTOTPStage
from authentik.stages.authenticator_validate.models import AuthenticatorValidateStage, default_device_classes
from authentik.stages.authenticator_webauthn.models import AuthenticatorWebAuthnStage
from authentik.stages.identification.models import IdentificationStage
from authentik.stages.password.models import PasswordStage
from authentik.stages.user_login.models import UserLoginStage


def stages(flow, *, stock=False):
    if flow.bindings.filter(enabled=True).exists():
        raise RuntimeError("Review custom flow policies")
    bindings = list(FlowStageBinding.objects.filter(target=flow).order_by("order"))
    for binding in bindings:
        if binding.invalid_response_action != "retry":
            raise RuntimeError("Review custom stage error handling")
        policies = binding.bindings.filter(enabled=True)
        if not policies.exists():
            continue
        # The stock policies skip the password or MFA for source/passwordless
        # logins. Disable only these exact upstream expressions.
        optional = {
            "default-authentication-password": (
                "password", 'not hasattr(flow_plan.context.get("pending_user"), "backend")'),
            "default-authentication-mfa-validation": (
                "authenticator-validate",
                'not (flow_plan.context.get("auth_method") == "auth_webauthn_pwl")'),
        }
        if not stock or binding.stage.name not in optional:
            raise RuntimeError("Review custom stage policies")
        kind, condition = optional[binding.stage.name]
        policy = policies.get()
        expression = ExpressionPolicy.objects.get(
            pk=policy.policy_id, name=f"default-authentication-flow-{kind}-stage")
        expected = ('flow_plan = request.context.get("flow_plan")\n'
                    'if not flow_plan:\n    return True\nreturn ' + condition)
        if ast.dump(ast.parse(expression.expression)) != ast.dump(ast.parse(expected)):
            raise RuntimeError("Review custom authentication policies")
        policy.enabled = False
        policy.save(update_fields=["enabled"])
    return [binding.stage.name for binding in bindings]


def enforce_factor(stage, setup, totp):
    expected = ["static", "totp", "webauthn"]
    allowed = {setup.pk, totp.pk}
    configured = set(stage.configuration_stages.values_list("pk", flat=True))
    if (stage.last_auth_threshold != "seconds=0" or stage.webauthn_additional_accepted_origins
            or stage.webauthn_allowed_device_types.exists()):
        raise RuntimeError("Review MFA trust settings")
    if (stage.not_configured_action == "configure" and stage.device_classes == expected
            and stage.webauthn_user_verification == "required" and configured == allowed):
        return
    if (stage.not_configured_action != "skip" or stage.device_classes != default_device_classes()
            or stage.webauthn_user_verification not in ("preferred", "required") or configured):
        raise RuntimeError("Review custom MFA settings")
    stage.not_configured_action = "configure"
    stage.device_classes = expected
    stage.webauthn_user_verification = "required"
    stage.save(update_fields=["not_configured_action", "device_classes", "webauthn_user_verification"])
    stage.configuration_stages.set([setup, totp])


def configure_passkeys():
    brand = Brand.objects.get()
    if (brand.domain != "authentik-default" or brand.flow_authentication.slug != "default-authentication-flow"
            or brand.flow_user_settings.slug != "default-user-settings-flow"
            or Source.objects.filter(enabled=True).exclude(slug="authentik-built-in").exists()
            or Provider.objects.filter(authentication_flow__isnull=False).exists()):
        raise RuntimeError("Review custom brand, source or provider sign-in")
    # Source flows require an external IdP. The stock setup flow becomes
    # inaccessible once akadmin has a password. Never mutate that credential.
    admin = User.objects.get(username="akadmin", is_active=True)
    if not admin.is_superuser or not admin.has_usable_password() or admin.password_device.locked_at:
        raise RuntimeError("Check independent akadmin access before enforcing MFA")
    for slug, name in [
        ("default-source-authentication", "default-source-authentication-if-sso"),
        ("default-source-enrollment", "default-source-enrollment-if-sso"),
        ("initial-setup", "default-oobe-password-usable"),
    ]:
        guard = Flow.objects.get(slug=slug).bindings.filter(enabled=True).get()
        policy = ExpressionPolicy.objects.get(pk=guard.policy_id, name=name)
        expected = ("return ak_is_sso_flow" if slug != "initial-setup" else """
akadmin = ak_user_by(username="akadmin")
started_by = context.get("goauthentik.io/core/setup/started-by")
if started_by != "setup":
    setup_url = request.http_request.build_absolute_uri("/")
    ak_message(f"Access the authentik setup by navigating to {setup_url}")
    return False
return akadmin is None or not akadmin.has_usable_password()
""")
        if (guard.negate or guard.dry_run or guard.failure_result or guard.expiring
                or ast.dump(ast.parse(policy.expression)) != ast.dump(ast.parse(expected))):
            raise RuntimeError("Review source and initial setup policies")
    trusted = ["default-authentication-flow", "arbor-passkey", "default-source-authentication",
               "default-source-enrollment", "initial-setup"]
    if (Flow.objects.filter(designation__in=["authentication", "enrollment", "recovery"])
            .exclude(slug__in=trusted + ["arbor-recovery"]).exists()
            or FlowStageBinding.objects.filter(stage__in=UserLoginStage.objects.all())
            .exclude(target__slug__in=trusted).exists()):
        raise RuntimeError("Review alternate sign-in or enrollment flows")
    login = IdentificationStage.objects.get(
        name="default-authentication-identification", enrollment_flow=None,
        recovery_flow=None, password_stage=None, webauthn_stage=None)
    password = PasswordStage.objects.get(name="default-authentication-password")
    validation = AuthenticatorValidateStage.objects.get(name="default-authentication-mfa-validation")
    finish = UserLoginStage.objects.get(name="default-authentication-login")
    if login.sources.exists() or stages(brand.flow_authentication, stock=True) != [
            login.name, password.name, validation.name, finish.name]:
        raise RuntimeError("Review the customized password flow")
    setup = AuthenticatorWebAuthnStage.objects.get(name="default-authenticator-webauthn-setup")
    backup = AuthenticatorStaticStage.objects.get(name="default-authenticator-static-setup")
    totp = AuthenticatorTOTPStage.objects.get(name="default-authenticator-totp-setup")
    for stage in (setup, backup, totp):
        if (not stage.configure_flow or stage.configure_flow.authentication != "require_authenticated"
                or stages(stage.configure_flow) != [stage.name]):
            raise RuntimeError("Review the authenticator enrollment flows")
    if (setup.resident_key_requirement, setup.user_verification) != ("required", "required"):
        setup.resident_key_requirement = setup.user_verification = "required"
        setup.save(update_fields=["resident_key_requirement", "user_verification"])
    enforce_factor(validation, setup, totp)

    # A separate, userless WebAuthn challenge requires a discoverable credential
    # and verified PIN/biometrics. The password flow retains both mandatory stages.
    flow = Flow.objects.get(slug="arbor-passkey", designation="authentication",
                            authentication="require_unauthenticated")
    key = AuthenticatorValidateStage.objects.get(
        name="arbor-passkey-validation", device_classes=["webauthn"],
        last_auth_threshold="seconds=0", webauthn_additional_accepted_origins=[],
        not_configured_action="deny", webauthn_user_verification="required")
    if login.passwordless_flow_id not in (None, flow.pk):
        raise RuntimeError("Review custom passwordless sign-in")
    if key.configuration_stages.exists() or key.webauthn_allowed_device_types.exists():
        raise RuntimeError("Review custom passkey validation settings")
    # Retire only the two prefix bindings inserted by the prior Arbor policy.
    # Leave shared stage objects and existing sessions intact.
    if stages(flow) == [login.name, password.name, key.name, finish.name]:
        for stage, order in ((login, 0), (password, 5)):
            binding = FlowStageBinding.objects.get(target=flow, stage=stage, order=order)
            if binding.bindings.exists():
                raise RuntimeError("Review custom passkey stage policies")
            binding.delete()
    if stages(flow) != [key.name, finish.name]:
        raise RuntimeError("Review the Arbor passkey stages")
    if not login.passwordless_flow_id:
        login.passwordless_flow = flow
        login.save(update_fields=["passwordless_flow"])
    if brand.flow_authentication.title == "Welcome to authentik!":
        brand.flow_authentication.title = "Sign in to Arbor with a passkey or password"
        brand.flow_authentication.save(update_fields=["title"])
    if flow.title == "Sign in to Arbor":
        flow.title = "Use your Arbor passkey"
        flow.save(update_fields=["title"])
    return setup, totp
