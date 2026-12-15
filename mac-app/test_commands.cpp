// Console commands for the macOS build only; the iOS app does not contain them.
//
// "cmd <text>" in the input script (input_script.cpp) queues a line here, so every campaign map can
// be loaded, checked and have its shaders recorded without playing the story to its end. The game's
// own player controller runs the line, as its console would:
//   cmd open Jungle2a_P        travel to a map
//   cmd checkpoint Jungle2a_01 make a checkpoint of the game's own list current, and load it
//
// Addresses belong to default.xex 0.0.0.1 (title 41560816, media 09FF5403).

#include "wolverine_pch.h"

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <sstream>
#include <string>
#include <vector>

REX_EXTERN(sub_824A88C8);
REX_EXTERN(sub_8243C750);

namespace {
std::mutex g_lock;
std::vector<std::string> g_commands;

uint32_t LoadWord(const uint8_t* base, uint32_t address) {
  uint32_t value;
  std::memcpy(&value, base + address, sizeof(value));
  return __builtin_bswap32(value);
}

void StoreWord(uint8_t* base, uint32_t address, uint32_t value) {
  value = __builtin_bswap32(value);
  std::memcpy(base + address, &value, sizeof(value));
}

// An FString over guest stack memory: the header at `address`, the characters behind it.
void StoreString(uint8_t* base, uint32_t address, const std::string& text) {
  const uint32_t characters = address + 16;
  for (size_t i = 0; i <= text.size(); ++i) {
    base[characters + 2 * i] = 0;
    base[characters + 2 * i + 1] = i < text.size() ? uint8_t(text[i]) : 0;
  }
  StoreWord(base, address, characters);
  StoreWord(base, address + 4, uint32_t(text.size() + 1));
  StoreWord(base, address + 8, uint32_t(text.size() + 1));
}

// Calls the virtual function at `offset` of a guest object's table; the arguments are already set.
uint32_t CallVirtual(PPCContext& ctx, uint8_t* base, uint32_t object, uint32_t offset) {
  REX_CALL_INDIRECT_FUNC(LoadWord(base, LoadWord(base, object) + offset));
  return ctx.r3.u32;
}

// What New Game does for its first checkpoint (sub_82982810): the checkpoint manager looks the
// checkpoint up, takes its persistent map, level, checkpoint and act names as the current data, and
// travels there.
void LoadCheckpoint(PPCContext& ctx, uint8_t* base, uint32_t game, const std::string& name,
                    uint32_t scratch) {
  ctx.r3.u64 = game;
  const uint32_t manager = CallVirtual(ctx, base, game, 1052);
  uint32_t provider = 0;
  if (manager) {
    StoreString(base, scratch + 96, name);
    StoreWord(base, scratch + 80, 0);
    ctx.r3.u64 = manager;
    ctx.r4.u64 = scratch + 96;
    ctx.r5.u64 = scratch + 80;
    provider = CallVirtual(ctx, base, manager, 1064);
  }
  std::fprintf(stderr, "console: checkpoint '%s': manager %08X, provider %08X\n", name.c_str(),
               manager, provider);
  if (!provider) {
    return;
  }
  constexpr uint32_t kNames[4] = {124, 132, 140, 184};
  std::memset(base + scratch, 0, 64);
  for (uint32_t i = 0; i < 4; ++i) {
    ctx.r3.u64 = provider + kNames[i];
    ctx.r4.u64 = scratch + 16 * i;
    sub_824A88C8(ctx, base);  // FName::ToString
  }
  ctx.r3.u64 = manager;
  ctx.r4.u64 = scratch;
  ctx.r5.u64 = scratch + 16;
  ctx.r6.u64 = scratch + 32;
  ctx.r7.u64 = scratch + 48;
  CallVirtual(ctx, base, manager, 1000);
  for (uint32_t i = 0; i < 4; ++i) {
    ctx.r3.u64 = scratch + 16 * i;
    sub_8243C750(ctx, base);  // ~FString
  }
  ctx.r3.u64 = manager;
  CallVirtual(ctx, base, manager, 1036);
  StoreString(base, scratch + 96, "");
  ctx.r3.u64 = manager;
  ctx.r4.u64 = scratch + 96;
  CallVirtual(ctx, base, manager, 1016);
}

// APlayerController::ConsoleCommand(const FString& command, bool write_to_log); r3 takes the result.
void ConsoleCommand(PPCContext& ctx, uint8_t* base, uint32_t controller, const std::string& text,
                    uint32_t scratch) {
  std::memset(base + scratch, 0, 16);
  StoreString(base, scratch + 16, text);
  ctx.r3.u64 = scratch;
  ctx.r4.u64 = controller;
  ctx.r5.u64 = scratch + 16;
  ctx.r6.u64 = 1;
  CallVirtual(ctx, base, controller, 368);
  std::string result;
  const uint32_t data = LoadWord(base, scratch);
  for (uint32_t i = 0; data && i + 1 < LoadWord(base, scratch + 4); ++i) {
    result += char(base[data + 2 * i + 1]);
  }
  std::fprintf(stderr, "console: '%s' -> '%s'\n", text.c_str(), result.c_str());
}
}  // namespace

void RunConsoleCommand(const std::string& text) {
  std::lock_guard lock(g_lock);
  g_commands.push_back(text);
}

// AWGameInfo::execTickNative, once per frame on the main thread; r3 is the game info. Queued lines
// run before it, with the caller's registers put back afterwards.
REX_EXTERN(__imp__sub_82970990);
REX_HOOK_RAW(sub_82970990) {
  std::vector<std::string> commands;
  {
    std::lock_guard lock(g_lock);
    commands.swap(g_commands);
  }
  for (const std::string& command : commands) {
    const PPCContext saved = ctx;
    const uint32_t game = ctx.r3.u32;
    ctx.r1.u64 -= 2048;
    ctx.r4.u64 = 0;
    const uint32_t controller = CallVirtual(ctx, base, game, 1148);  // GetPlayerController(0)
    if (command.starts_with("checkpoint ")) {
      LoadCheckpoint(ctx, base, game, command.substr(11, 100), ctx.r1.u32 + 512);
    } else if (controller) {
      ConsoleCommand(ctx, base, controller, command.substr(0, 400), ctx.r1.u32 + 512);
    } else {
      std::fprintf(stderr, "console: no player controller\n");
    }
    ctx = saved;
  }
  __imp__sub_82970990(ctx, base);
}
