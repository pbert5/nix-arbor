"""Test the developer grants with synthetic users in the disposable worker."""


def test_developer_apps():
    environ["ARBOR_DEVELOPER_APPS"] = json.dumps({
        "gitea": "http://127.0.0.1:9480/user/oauth2/Authentik/callback",
        "jenkins": "http://127.0.0.1:9481/securityRealm/finishLogin",
    })
    ash = User.objects.get(username="ash")
    admin = User.objects.get(username="akadmin")
    others = User.objects.get(username="synthetic")
    admins = Group.objects.get(name="authentik Admins")
    ash.groups.add(admins)
    bootstrap()

    def verify(user):
        user.email = user.username + "@example.invalid"
        user.save(update_fields=["email"])
        edit_claim(user, True)

    def check(slug, user, allowed, privileged=False):
        user = User.objects.get(pk=user.pk)
        req = RequestFactory().get("/", secure=True, HTTP_HOST="auth.arbor.home.arpa")
        req.brand = Brand.objects.get()
        req.user = user
        req.session = {}
        app = Application.objects.get(slug=slug)
        engine = PolicyEngine(app, user, req)
        engine.use_cache = False
        assert engine.build().passing == allowed, (slug, user.username, allowed)
        if allowed:
            provider = OAuth2Provider.objects.get(pk=app.provider_id)
            token = AccessToken(provider=provider, user=user, auth_time=now())
            token.scope = ["openid", "profile", "email"]
            token.id_token = IDToken.new(provider, token, req)
            view = UserInfoView()
            view.request = req
            view.token = token
            for claims in (token.id_token.to_dict(), json.loads(view.get(req).content)):
                assert claims["sub"] == user.uid and claims["email_verified"] is True
                assert claims["arbor_developer_roles"] == (["arbor-developer-admin"] if privileged else [])

    verify(ash)
    credentials = provision_developer_apps()
    for slug in ("gitea", "jenkins"):
        assert admin.groups.filter(name="arbor-" + slug).exists()
        check(slug, ash, True, True)
        check(slug, admin, False)
    verify(admin)
    for slug in ("gitea", "jenkins"):
        check(slug, admin, True, True)
        # Recreate the deployed policies to check both migration paths.
        policy = ExpressionPolicy.objects.get(name="Arbor developer OIDC " + slug)
        policy.expression = legacy_developer_policy(ash.uid, "arbor-" + slug, slug == "gitea")
        policy.save(update_fields=["expression"])
        provider = OAuth2Provider.objects.get(client_id="arbor-" + slug)
        provider.property_mappings.remove(developer_roles("arbor-" + slug))
        group = Group.objects.get(name="arbor-" + slug)
        ash.groups.remove(group)
        admin.groups.remove(group)
    assert provision_developer_apps() == credentials
    for slug in ("gitea", "jenkins"):
        check(slug, ash, True, True)
        check(slug, admin, True, True)
    # Also upgrade the intermediate version with roles already installed.
    policy = ExpressionPolicy.objects.get(name="Arbor developer OIDC gitea")
    policy.expression = developer_app_policy(ash.uid, admin.uid, "arbor-gitea", True)
    policy.save(update_fields=["expression"])
    check("gitea", admin, False)
    assert provision_developer_apps() == credentials
    check("gitea", admin, True, True)
    verify(others)
    others.groups.add(Group.objects.create(name="arbor-developer-admin"))
    for slug in ("gitea", "jenkins"):
        group = Group.objects.get(name="arbor-" + slug)
        check(slug, ash, True, True)
        check(slug, admin, True, True)
        check(slug, others, False)
        others.groups.add(group)
        check(slug, others, True)
        admin.groups.remove(group)
        check(slug, admin, False)
        admin.groups.add(group)
        admin.groups.remove(admins)
        check(slug, admin, False)
        admin.groups.add(admins)
    edit_claim(admin, False)
    check("jenkins", admin, False)
    check("gitea", admin, False)
    print("PASS developer grants restored for both pinned admins, policy upgrades, roles and revocation")


with transaction.atomic():
    test_developer_apps()
    transaction.set_rollback(True)
