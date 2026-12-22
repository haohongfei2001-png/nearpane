import { useEffect } from "react";
import { hydrateRoot } from "react-dom/client";
import Home from "./page";
import "./boards.css";
import "./additions.css";

// Let the shared release gate update the static fallback only after hydration.
function Website() {
  useEffect(() => {
    const script = document.createElement("script");
    script.type = "module";
    script.src = "assets/release.js";
    document.head.appendChild(script);
  }, []);
  return <Home />;
}
hydrateRoot(document.getElementById("nearpane")!, <Website />);
