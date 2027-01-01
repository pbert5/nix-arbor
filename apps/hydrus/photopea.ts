// Photopea cannot fetch a private Arbor URL. Only after the user chooses
// Open in Photopea, send the selected files via https://www.photopea.com/api/live.
export function openEditor(files: { id: number; url: string }[]) {
  const popup = window.open("about:blank", "_blank");
  if (!popup) throw new Error("Allow popups to open Photopea");
  const origin = "https://www.photopea.com";
  const frame = popup.document.createElement("iframe");
  frame.style.cssText = "position:fixed;inset:0;width:100%;height:100%;border:0";
  frame.title = popup.document.title = "Photopea";
  frame.referrerPolicy = "no-referrer";
  let busy = false;
  let rename: number | undefined;
  popup.addEventListener("message", async (event) => {
    if (event.origin !== origin || event.source !== frame.contentWindow ||
        event.data !== "done" || busy) return;
    if (rename !== undefined) {
      frame.contentWindow?.postMessage(`app.activeDocument.name="file_${rename}"`, origin);
      rename = undefined;
      return;
    }
    const file = files.shift();
    if (!file) return;
    busy = true;
    try {
      const response = await fetch(file.url, { redirect: "error" });
      if (!response.ok) throw new Error();
      const bytes = await response.arrayBuffer();
      frame.contentWindow?.postMessage(bytes, origin, [bytes]);
      rename = file.id;
    } catch {
      popup.alert("Could not open the selected file. Check your Arbor session.");
    } finally {
      busy = false;
    }
  });
  frame.src = origin;
  popup.document.body.append(frame);
}
