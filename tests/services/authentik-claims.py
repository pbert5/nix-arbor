"""Only run inside the disposable pinned Authentik integration worker."""
from authentik.providers.oauth2.id_token import IDToken
from authentik.providers.oauth2.models import AccessToken
from authentik.providers.oauth2.views.userinfo import UserInfoView
from authentik.policies.views import PolicyAccessView
from django.contrib.messages.storage.fallback import FallbackStorage


def test_native_claims():
    request = RequestFactory().get("/", secure=True, HTTP_HOST="auth.arbor.home.arpa")
    request.brand = Brand.objects.get()
    request.session = {}
    request._messages = FallbackStorage(request)
    admin = User.objects.get(username="akadmin")
    person = User.objects.create_user(username="claims-test", name="Test", email="test@example.invalid")

    def access(app, user):
        request.user = user
        view = PolicyAccessView()
        view.request = request
        view.application = app
        result = view.user_has_access()
        if not result.passing:
            denied = view.handle_no_permission_authenticated(result)
            assert b"private window" in denied.render().content
        return result

    def check(person, approved):
        for slug in ("romm", "grafana"):
            app = Application.objects.get(slug=slug)
            provider = OAuth2Provider.objects.get(pk=app.provider_id)
            result = access(app, person)
            assert result.passing == approved
            if not approved:
                assert any("private window" in text for text in result.messages)
            assert access(Application.objects.get(slug="arbor-" + slug), person).passing
            grant = AccessToken(provider=provider, user=person, auth_time=now())
            grant.scope = ["openid", "profile", "email"]
            grant.id_token = IDToken.new(provider, grant, request)
            view = UserInfoView()
            view.request = request
            view.token = grant
            for claims in [grant.id_token.to_dict(), json.loads(view.get(request).content)]:
                assert claims["preferred_username"] == person.username
                assert claims["email_verified"] is approved
                if approved:
                    assert claims["email"] == person.email
                else:
                    assert "email" not in claims

    for user in (admin, person):
        user.groups.add(*Group.objects.filter(name__in=["arbor-romm", "arbor-grafana"]))
        check(user, False)
    account("verify-email", person.username)
    check(person, True)
    # Keep the verified UID bound to its existing personal account even
    # when that person receives Authentik administration privileges.
    admins = Group.objects.create(name="test-personal-admins", is_superuser=True)
    person.groups.add(admins)
    person = User.objects.get(pk=person.pk)
    assert person.is_superuser
    policy = ExpressionPolicy.objects.get(name="Arbor native sign-in requires a verified email")
    policy.expression = policy.expression.removeprefix(ADMIN_EXPRESSION).replace(
        "(request.user.username.casefold() != 'akadmin' or managed)", "not request.user.is_superuser")
    policy.save(update_fields=["expression"])
    for slug in ("romm", "grafana"):
        assert not access(Application.objects.get(slug=slug), person).passing
    bootstrap()
    bootstrap()
    check(person, True)
    print("PASS verified personal administrator survives native policy migration")
    person.email = "changed@example.invalid"
    person.save()
    check(person, False)
    person.email = "test@example.invalid"
    person.save()
    account("revoke-email", person.username)
    check(person, False)
    print("PASS native app denial, emergency gateway, ID token and UserInfo, approval, changes and revocation")


with transaction.atomic():
    test_native_claims()
    transaction.set_rollback(True)
