{
  buildGoModule,
  buildNpmPackage,
  fetchFromGitHub,
  lib,
}:
let
  version = "0.9.0";
  src = fetchFromGitHub {
    owner = "hydrui";
    repo = "hydrui";
    rev = "v${version}";
    hash = "sha256-3oDzjuQXktkOUUVLaFGSEAtuO8TkxfXWEHnsZ1mJfUU=";
  };

  hydruiWww = buildNpmPackage {
    pname = "hydrui-www";
    inherit version src;

    VITE_HYDRUI_VERSION = version;
    npmDepsHash = "sha256-/tnGgnEAPke34SBTN/F0ZcSTdJPj6NpPsd8yuOwlRKQ=";

    # canvas is a native dependency of the documentation site, not the client.
    npmRebuildFlags = [ "--ignore-scripts" ];

    patches = [ ./photopea.patch ];
    postPatch = ''
      cp ${./photopea.ts} web/hydrui-client/src/photopea.ts
      substituteInPlace web/hydrui-util/scripts/pack.ts --replace-fail 'BROTLI_PARAM_QUALITY]: 11' 'BROTLI_PARAM_QUALITY]: 6'
      cd web/hydrui-client
      substituteInPlace vite.config.ts --replace-fail 'export default defineConfig({' 'export default defineConfig({ base: "/hydrui/",'
      substituteInPlace src/api/client.ts --replace-fail '"/hydrus"' '"/hydrui/hydrus"' --replace-fail '/bridge/' '/hydrui/bridge/'
      substituteInPlace src/components/screens/{LoginScreen/LoginScreen,NoAuthScreen/NoAuthScreen,MainScreen/MainScreen}.tsx --replace-quiet 'fetch("/login"' 'fetch("/hydrui/login"' --replace-quiet 'fetch("/logout"' 'fetch("/hydrui/logout"'
      substituteInPlace src/file/{swf/SWFViewer,video/OGVViewer}.tsx --replace-fail '"/assets/' '"/hydrui/assets/'
      substituteInPlace src/workers/bugreport.worker.ts --replace-fail '"/bug-report"' '"/hydrui/bug-report"'
      cd ../..
    '';

    buildPhase = ''
      runHook preBuild

      npm run --workspace web/hydrui-client build
      npm run --workspace web/hydrui-util pack

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall

      mkdir -p $out/share/hydrui/internal/webdata
      cp internal/webdata/*.pack $out/share/hydrui/internal/webdata

      runHook postInstall
    '';
  };
in
buildGoModule {
  pname = "hydrui-server";
  inherit version src;

  env.CGO_ENABLED = "0";
  subPackages = [
    "cmd/hydrui-server"
  ];

  patches = [ ./server.patch ];
  postPatch = ''
    substituteInPlace internal/server/index.html.tmpl --replace-fail 'href="/icon.svg"' 'href="/hydrui/icon.svg"' --replace-fail '{{.JSPath}}' '/hydrui{{.JSPath}}' --replace-fail '{{.CSSPath}}' '/hydrui{{.CSSPath}}'
  '';

  preBuild = ''
    cp ${hydruiWww}/share/hydrui/internal/webdata/*.pack ./internal/webdata
  '';

  postInstall = ''
    install -Dm444 LICENSE "$out/share/licenses/hydrui/LICENSE"
  '';

  vendorHash = "sha256-gwCUhW+8UDYpHu4oUPdY8x/cJB84X+V6Imvl+Rq6PO0=";

  meta = {
    description = "Remote web UI for the hydrus network client";
    homepage = "https://hydrui.dev";
    license = lib.licenses.isc;
    mainProgram = "hydrui-server";
  };
}
