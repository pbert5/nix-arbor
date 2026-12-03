# Project the public host catalog to Home Manager's OpenSSH directive names.
hosts:
builtins.mapAttrs (_: host: {
  HostName = host.hostname;
  User = host.user;
  IdentityFile = host.identityFile;
  IdentitiesOnly = host.identitiesOnly;
  IdentityAgent = host.identityAgent;
  AddKeysToAgent = host.addKeysToAgent;
  ForwardAgent = host.forwardAgent;
}) hosts
