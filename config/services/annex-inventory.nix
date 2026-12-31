# Only these live disk annexes belong in the webapp. Tape lab checkouts,
# replicated backups and the LTFS library are intentionally outside it.
{
  r640-0.local = {
    title = "Local archive";
    path = "/var/lib/arbor-annex-local/archive";
    create = true;
  };
  t320-0 = {
    big = {
      title = "GameLibrary · HDD";
      path = "/big/GameLibrary";
      mount = "/big/GameLibrary";
      uuid = "e9499233-30e9-491f-9ead-b4a6d85fde0f";
    };
    fast = {
      title = "GameLibrary · SSD";
      path = "/fast/GameLibrary";
      mount = "/fast";
      uuid = "63765ae8-0b81-4196-bfe8-29f0b3ae667e";
    };
  };
}
