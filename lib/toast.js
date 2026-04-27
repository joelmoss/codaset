import { Sourdough } from "unbundle:sourdough-toast";

if (!("_sourdoughBooted" in globalThis)) {
  const sourdough = new Sourdough({
    richColors: true,
    yPosition: "bottom",
    xPosition: "center",
  });
  sourdough.boot();

  globalThis._sourdoughBooted = true;
}

export { toast as default } from "unbundle:sourdough-toast";
