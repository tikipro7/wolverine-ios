#import "background_shaders.h"
#import <Foundation/Foundation.h>

#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <format>
#include <string>
#include <vector>

#include <rex/app/title_app.h>
#include <rex/apu/audio_system.h>
#include <rex/logging/log_category.h>
#include <rex/ui/ui_system.h>

#include "wolverine_init.h"
#include "cpu_report.h"
#include "renderer_options.h"
#include "shader_store_seed.h"
#include "game_overlay.h"
#include "game_settings.h"

#include <SDL3/SDL_hints.h>
#include <SDL3/SDL_main.h>

namespace {

// What installing the shipped shader store did, logged once logging is up.
std::vector<std::string> g_shader_store_seeding;

class WolverineApp final : public rex::app::TitleApp {
 public:
  WolverineApp() : TitleApp("wolverine", kPPCImageConfig) {
    wolverine::ConfigureShaders(background_shaders::Enabled(wolverine::kBackgroundByDefault));
  }

 protected:
  rex::Result<void> OnTitleLaunch(rex::kernel::TitleRuntime& title) override {
    for (const std::string& line : g_shader_store_seeding) {
      REXLOG_INFO("Shader store: {}", line);
    }
    return TitleApp::OnTitleLaunch(title);
  }
};

// The direct Metal driver when the app bundles it, otherwise Vulkan on MoltenVK. Setting
// WOLVERINE_GPU=vulkan in the environment selects Vulkan either way.
void AppendGraphicsDriver(std::vector<std::string>& settings) {
  NSString* metal = [NSBundle.mainBundle.privateFrameworksPath
      stringByAppendingPathComponent:@"librexgpu-xenos-metal.dylib"];
  const char* choice = std::getenv("WOLVERINE_GPU");
  const bool vulkan = choice && std::string(choice) == "vulkan";
  if (!vulkan && [NSFileManager.defaultManager fileExistsAtPath:metal]) {
    settings.emplace_back("--gpu.driver=metal");
    return;
  }
  for (const char* setting : {
           "--gpu.driver=vulkan",
           "--gpu.vulkan.async_skip_incomplete_frames=false",
           "--gpu.anisotropic_override=-1",
       }) {
    settings.emplace_back(setting);
  }
}

// GameSir X5 Lite in Switch mode enumerates as a Nintendo Switch Pro
// Controller; SDL needs this mapping or the sticks and D-pad stay dead.
// Same mapping that fixed Left 4 Dead 2. Seed it into Documents (where the
// runtime looks for gamecontrollerdb.txt) only when the user has none, so a
// hand-placed file is never overwritten.
void SeedGameControllerDB(NSString* documentsPath) {
  NSString* path = [documentsPath stringByAppendingPathComponent:@"gamecontrollerdb.txt"];
  if ([NSFileManager.defaultManager fileExistsAtPath:path]) {
    return;
  }
  NSString* mapping =
      @"050000007e05000009200000ff870000,Nintendo Switch Pro Controller,"
      @"a:b0,b:b1,back:b8,dpdown:h0.4,dpleft:h0.8,dpright:h0.2,dpup:h0.1,"
      @"guide:b9,leftshoulder:b4,leftstick:b6,lefttrigger:a2,leftx:a0,lefty:a1,"
      @"misc1:b11,rightshoulder:b5,rightstick:b7,righttrigger:a5,rightx:a3,"
      @"righty:a4,start:b10,x:b2,y:b3,\n";
  NSError* error = nil;
  if ([mapping writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
    NSLog(@"Seeded gamecontrollerdb.txt (GameSir X5 Lite / Switch Pro mapping)");
  } else {
    NSLog(@"Could not seed gamecontrollerdb.txt: %@", error);
  }
}

}  // namespace

int main(int argc, char** argv) {
  @autoreleasepool {
    NSURL* documents = [[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory
                                                            inDomains:NSUserDomainMask].firstObject;
    const char* path = documents.fileSystemRepresentation;
    if (!path) {
      NSLog(@"X-Men Origins: Wolverine could not find the app's Documents directory.");
      return 1;
    }

    SeedGameControllerDB(documents.path);
    const std::string root(path);
    // Prefer an extracted disc in Documents/game; fall back to the ISO.
    const std::string folder = root + "/game";
    NSString* folder_xex =
        [NSString stringWithUTF8String:(folder + "/default.xex").c_str()];
    const bool has_folder =
        [NSFileManager.defaultManager fileExistsAtPath:folder_xex];
    const std::string game_root =
        has_folder ? folder : root + "/X-Men Origins - Wolverine.iso";
    NSLog(@"Wolverine game source: %@",
          has_folder ? @"Documents/game (extracted folder)"
                     : @"Documents/X-Men Origins - Wolverine.iso (ISO fallback)");
    std::vector<std::string> settings{
        "--app.root=" + root,
        "--title.game_root=" + game_root,
        "--ui.sdl.high_pixel_density=false",
        "--apu.driver=remoteio",
        "--hid.shared_pads=true",
        // Xbox system dialogs (keyboard, message boxes) answer with their default instead of
        // showing the runtime's window, which touch and gamepad input do not reach.
        "--kernel.headless=true",
    };
    AppendGraphicsDriver(settings);
    AppendGraphicsPreferences(settings);
    for (int i = 1; i < argc; ++i) {
      settings.emplace_back(argv[i]);
    }
    {
      const auto start = std::chrono::steady_clock::now();
      g_shader_store_seeding = shader_store::SeedFromBundle();
      g_shader_store_seeding.push_back(std::format(
          "seeding took {} ms", std::chrono::duration_cast<std::chrono::milliseconds>(
                                    std::chrono::steady_clock::now() - start)
                                    .count()));
    }
    SDL_SetHint(SDL_HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight");
    WolverineApp game;
    if (game.Init(rex::CLIArgList::Parse(settings))) {
      GameOverlay* overlay = nil;
      if (const auto window = game.GetUI().GetNativeWindow();
          window && window->type == rex::NativeWindow::Type::kUIKit) {
        UIWindow* uiWindow = (__bridge UIWindow*)window->window;
        overlay = [[GameOverlay alloc] initWithGraphics:game.GetGraphics()];
        overlay.frame = uiWindow.bounds;
        [uiWindow addSubview:overlay];
      }
      if (game.LaunchTitle()) {
        auto audioReport = std::chrono::steady_clock::now();
        uint64_t audioUnderruns = 0;
        CpuReport cpuReport;
        while (game.RunFrame()) {
          @autoreleasepool {
            [overlay refresh];
          }
          if (const std::string line = cpuReport.Update(); !line.empty()) {
            REXLOG_INFO("{}", line);
          }
          // Every 5 s, log mix periods in which a game audio stream had nothing queued.
          if (const auto now = std::chrono::steady_clock::now();
              now - audioReport >= std::chrono::seconds(5)) {
            const rex::apu::AudioStats stats = game.GetAudio().GetStats();
            if (stats.underruns != audioUnderruns) {
              REXLOG_INFO("Audio: {} empty stream periods in the last 5 s; {} streams, {} frames "
                          "queued, latency {} us",
                          stats.underruns - audioUnderruns, stats.open_streams,
                          stats.queued_frames, stats.latency_us);
              audioUnderruns = stats.underruns;
            }
            audioReport = now;
          }
        }
      }
      [overlay disconnect];
    }
    return game.Shutdown();
  }
}
