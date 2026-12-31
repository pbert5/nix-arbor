builtins.mapAttrs (_: dashboard: dashboard // { path = "/d/${dashboard.uid}"; }) {
  hosts = {
    uid = "arbor-hosts";
    title = "Host metrics";
  };
  services = {
    uid = "arbor-http";
    title = "Service health";
  };
  security = {
    uid = "arbor-security";
    title = "Security controls";
  };
  registry = {
    uid = "arbor-registry";
    title = "Registry & coordination";
    pages = {
      registry = "/arbor/registry";
      coordination = "/arbor/coordination";
    };
  };
}
