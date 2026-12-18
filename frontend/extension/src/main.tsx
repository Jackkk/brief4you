import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { I18nProvider } from "../../src/i18n";
import "../../src/styles.css";
import "./ext.css";
import SidePanel from "./SidePanel";
import { startSession } from "./session";

// The saved token is read before the first screen, so a signed-in user never sees "Sign in" flash.
void startSession().then(() => {
  createRoot(document.getElementById("root")!).render(
    <StrictMode>
      <I18nProvider>
        <SidePanel />
      </I18nProvider>
    </StrictMode>,
  );
});
