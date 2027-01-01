def test_legacy_t320():
    app = Application.objects.get(slug="arbor-t320-0")
    binding = PolicyBinding.objects.get(target=app)
    old = binding.group
    assert old.name == "arbor-annex"
    binding.group = Group.objects.get(name="arbor-homepage")
    binding.save(update_fields=["group"])
    members = set(binding.group.users.values_list("pk", flat=True))
    # Never adopt an existing unrelated group or replace a custom binding.
    try:
        bootstrap()
    except PolicyBinding.DoesNotExist:
        pass
    else:
        raise AssertionError("Accepted conflicting T320 group")
    old.name = "fixture-previous-annex"
    old.save(update_fields=["name"])
    binding.negate = True
    binding.save(update_fields=["negate"])
    try:
        bootstrap()
    except RuntimeError as error:
        assert "legacy T320" in str(error)
    else:
        raise AssertionError("Replaced custom T320 policy")
    assert not Group.objects.filter(name="arbor-annex").exists()
    binding.negate = False
    binding.save(update_fields=["negate"])
    bootstrap()
    bootstrap()
    binding.refresh_from_db()
    assert binding.group.name == "arbor-annex" and set(binding.group.users.values_list("username", flat=True)) == {"akadmin"}
    assert set(Group.objects.get(name="arbor-homepage").users.values_list("pk", flat=True)) == members
    print("PASS legacy T320 Homepage proxy moves to an admin-only annex group exactly once")


test_legacy_t320()
