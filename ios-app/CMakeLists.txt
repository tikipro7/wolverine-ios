cmake_minimum_required(VERSION 3.25)

project(wolverine_ios LANGUAGES CXX OBJCXX)
add_subdirectory(../ios-cpu ios-cpu)

set(REXGLUE_IOS_SOURCE "" CACHE PATH "Patched ReXGlue 0.13.1 source tree")
set(REXGLUE_IOS_LIB_DIR "${REXGLUE_IOS_SOURCE}/out/ios-arm64"
    CACHE PATH "Directory containing the Release iOS runtime libraries")
set(WOLVERINE_BUNDLE_IDENTIFIER "org.wolverinerecomp.ios"
    CACHE STRING "Bundle identifier for the local X-Men Origins: Wolverine build")

set(WOLVERINE_APP_ICON_ASSETS "${CMAKE_CURRENT_SOURCE_DIR}/../local/AppIcon.xcassets"
    CACHE PATH "Optional local asset catalog containing AppIcon")
# Bundled icon: AppIcon.png.b64 holds the 1024x1024 PNG as text so it can
# live in the code-only public repo; decode it into an asset catalog in the
# build tree unless a local catalog was provided.
if (NOT IS_DIRECTORY "${WOLVERINE_APP_ICON_ASSETS}/AppIcon.appiconset"
    AND EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/AppIcon.png.b64")
  set(wolverine_bundled_icon "${CMAKE_CURRENT_BINARY_DIR}/AppIcon.xcassets")
  file(MAKE_DIRECTORY "${wolverine_bundled_icon}/AppIcon.appiconset")
  file(WRITE "${wolverine_bundled_icon}/AppIcon.appiconset/Contents.json" [=[
{
  "images" : [
    {
      "filename" : "AppIcon1024.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
]=])
  execute_process(
    COMMAND base64 -D -i "${CMAKE_CURRENT_SOURCE_DIR}/AppIcon.png.b64"
            -o "${wolverine_bundled_icon}/AppIcon.appiconset/AppIcon1024.png"
    RESULT_VARIABLE wolverine_icon_decode)
  if (NOT wolverine_icon_decode EQUAL 0)
    execute_process(
      COMMAND base64 --decode "${CMAKE_CURRENT_SOURCE_DIR}/AppIcon.png.b64"
      OUTPUT_FILE "${wolverine_bundled_icon}/AppIcon.appiconset/AppIcon1024.png"
      RESULT_VARIABLE wolverine_icon_decode)
  endif ()
  if (wolverine_icon_decode EQUAL 0)
    set(WOLVERINE_APP_ICON_ASSETS "${wolverine_bundled_icon}")
  else ()
    message(WARNING "Could not decode bundled AppIcon.png.b64; building without icon")
  endif ()
endif ()
if (IS_DIRECTORY "${WOLVERINE_APP_ICON_ASSETS}/AppIcon.appiconset")
  set(wolverine_icon_info [=[
    <key>CFBundleIcons</key>
    <dict>
        <key>CFBundlePrimaryIcon</key>
        <dict>
            <key>CFBundleIconName</key>
            <string>AppIcon</string>
            <key>CFBundleIconFiles</key>
            <array><string>AppIcon60x60</string></array>
        </dict>
    </dict>
    <key>CFBundleIcons~ipad</key>
    <dict>
        <key>CFBundlePrimaryIcon</key>
        <dict>
            <key>CFBundleIconName</key>
            <string>AppIcon</string>
            <key>CFBundleIconFiles</key>
            <array><string>AppIcon60x60</string><string>AppIcon76x76</string></array>
        </dict>
    </dict>
]=])
endif()

if (NOT EXISTS "${REXGLUE_IOS_SOURCE}/thirdparty/sdl3/include/SDL3/SDL_main.h")
  message(FATAL_ERROR "Set REXGLUE_IOS_SOURCE to the patched ReXGlue checkout with submodules")
endif ()

add_executable(wolverine MACOSX_BUNDLE main.mm game_overlay.mm game_settings.mm guest_hooks.mm
  shader_store_sharing.mm ../game_fixes.cpp)
set_target_properties(wolverine PROPERTIES
  CXX_STANDARD 23 CXX_STANDARD_REQUIRED ON CXX_EXTENSIONS OFF
  MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/Info.plist.in"
  MACOSX_BUNDLE_GUI_IDENTIFIER "${WOLVERINE_BUNDLE_IDENTIFIER}"
  OBJCXX_STANDARD 23 OBJCXX_STANDARD_REQUIRED ON OBJCXX_EXTENSIONS OFF
  XCODE_ATTRIBUTE_CODE_SIGN_ENTITLEMENTS "${CMAKE_CURRENT_SOURCE_DIR}/App.entitlements"
  BUILD_WITH_INSTALL_RPATH ON INSTALL_RPATH "@executable_path/Frameworks")
target_include_directories(wolverine PRIVATE
  "${REXGLUE_IOS_SOURCE}/include" "${REXGLUE_SDK}/include" "${WOLVERINE_GENERATED_DIR}"
  "${CMAKE_CURRENT_SOURCE_DIR}/.."
  "${REXGLUE_IOS_SOURCE}/thirdparty/sdl3/include")
target_compile_definitions(wolverine PRIVATE REX_PHYSICAL_OFFSET_IN_CODE=1)
target_compile_options(wolverine PRIVATE -fexperimental-library -fno-char8_t -fobjc-arc)
target_link_libraries(wolverine PRIVATE wolverine_ios_cpu
  "-framework Foundation" "-framework UIKit" "-framework CoreGraphics"
  "-framework UniformTypeIdentifiers")

set(linked_libraries rexbase rexppc rexapp rexkernel rexxam rexxbdm SDL3.0 rexgpu-xenos-vulkan)
set(runtime_modules rexfilesystem rexhid rexapu rexui rexgpu rexapu-sdl3
    rexhid-sdl3 rexui-sdl3)
set(bundled_libraries)
foreach (name IN LISTS linked_libraries runtime_modules)
  set(library "${REXGLUE_IOS_LIB_DIR}/lib${name}.dylib")
  if (NOT EXISTS "${library}")
    message(FATAL_ERROR "Missing iOS runtime library ${library}")
  endif ()
  list(APPEND bundled_libraries "${library}")
  if (name IN_LIST linked_libraries)
    target_link_libraries(wolverine PRIVATE "${library}")
  endif ()
endforeach ()

add_library(wolverine_remoteio SHARED remoteio.mm)
set_target_properties(wolverine_remoteio PROPERTIES
  OUTPUT_NAME rexapu-remoteio
  BUILD_WITH_INSTALL_RPATH ON INSTALL_RPATH "@loader_path"
  OBJCXX_STANDARD 23 OBJCXX_STANDARD_REQUIRED ON OBJCXX_EXTENSIONS OFF)
target_include_directories(wolverine_remoteio PRIVATE "${REXGLUE_SDK}/include")
target_compile_options(wolverine_remoteio PRIVATE -fexperimental-library -fno-char8_t -fobjc-arc)
target_link_libraries(wolverine_remoteio PRIVATE
  "${REXGLUE_IOS_LIB_DIR}/librexbase.dylib" objc
  "-framework Foundation" "-framework AVFoundation" "-framework AudioToolbox")
add_dependencies(wolverine wolverine_remoteio)

set(WOLVERINE_METAL_DRIVER "" CACHE FILEPATH "librexgpu-xenos-metal.dylib built by metal-driver/build-ios.sh")
if (WOLVERINE_METAL_DRIVER)
  if (NOT EXISTS "${WOLVERINE_METAL_DRIVER}")
    message(FATAL_ERROR "Missing Metal driver ${WOLVERINE_METAL_DRIVER}")
  endif ()
  list(APPEND bundled_libraries "${WOLVERINE_METAL_DRIVER}")
endif ()
list(APPEND bundled_libraries "$<TARGET_FILE:wolverine_remoteio>")

set_property(TARGET wolverine APPEND PROPERTY LINK_DEPENDS "${bundled_libraries}")
add_custom_command(TARGET wolverine POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E make_directory "$<TARGET_BUNDLE_DIR:wolverine>/Frameworks"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different ${bundled_libraries}
          "$<TARGET_BUNDLE_DIR:wolverine>/Frameworks"
  VERBATIM)

# The shader store recorded while playing (local/shader-store, made with
# tools/merge_shader_store.py), shipped in the app and installed at launch by shader_store_seed.h.
# It holds game microcode, so it stays in the private local folder.
set(WOLVERINE_SHADER_STORE "${CMAKE_CURRENT_SOURCE_DIR}/../local/shader-store"
    CACHE PATH "Optional folder of recorded shader store files to ship in the app")
file(GLOB store_files CONFIGURE_DEPENDS "${WOLVERINE_SHADER_STORE}/*.xsh" "${WOLVERINE_SHADER_STORE}/*.xpso")
if (store_files)
  set_property(TARGET wolverine APPEND PROPERTY LINK_DEPENDS "${store_files}")
  add_custom_command(TARGET wolverine POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E make_directory "$<TARGET_BUNDLE_DIR:wolverine>/shader-store"
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${store_files}
            "$<TARGET_BUNDLE_DIR:wolverine>/shader-store"
    VERBATIM)
endif ()

if (wolverine_icon_info)
  file(GLOB_RECURSE icon_files CONFIGURE_DEPENDS "${WOLVERINE_APP_ICON_ASSETS}/*")
  set_property(TARGET wolverine APPEND PROPERTY LINK_DEPENDS "${icon_files}")
  add_custom_command(TARGET wolverine POST_BUILD
    COMMAND xcrun actool --compile "$<TARGET_BUNDLE_DIR:wolverine>"
            --platform iphoneos --minimum-deployment-target "${CMAKE_OSX_DEPLOYMENT_TARGET}"
            --target-device iphone --target-device ipad --app-icon AppIcon
            --output-partial-info-plist "${CMAKE_CURRENT_BINARY_DIR}/AppIcon-info.plist"
            "${WOLVERINE_APP_ICON_ASSETS}"
    VERBATIM)
endif()
