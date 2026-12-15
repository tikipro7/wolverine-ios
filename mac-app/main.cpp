// Windowed macOS host for the same translated code, for testing without a phone.

#include <rex/app/title_app.h>

#include "generated/default/wolverine_init.h"
#include "renderer_options.h"

void StartInputScript();  // input_script.cpp

class WolverineApp : public rex::app::TitleApp {
 public:
  WolverineApp() : TitleApp("wolverine", kPPCImageConfig) {
    // WOLVERINE_BACKGROUND_SHADERS=1 or 0 stands for the switch in the iOS app's settings.
    const char* background = std::getenv("WOLVERINE_BACKGROUND_SHADERS");
    wolverine::ConfigureShaders(background ? *background == '1' : wolverine::kBackgroundByDefault);
  }

 protected:
  rex::Result<void> OnTitleLaunch(rex::kernel::TitleRuntime& title) override {
    StartInputScript();
    return TitleApp::OnTitleLaunch(title);
  }
};

REX_TITLE_APP(WolverineApp)
