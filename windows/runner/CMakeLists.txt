cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

set(AXIOM_RUST_MANIFEST "${CMAKE_SOURCE_DIR}/../native/Cargo.toml")
set(AXIOM_RUST_TARGET "x86_64-pc-windows-msvc")
set(AXIOM_RUST_OUT_DIR "${CMAKE_SOURCE_DIR}/../native/target/${AXIOM_RUST_TARGET}/release")
set(AXIOM_WIN_NATIVE_LIB "${AXIOM_RUST_OUT_DIR}/axiom_win_native.lib")
set(AXIOM_CORE_DLL "${AXIOM_RUST_OUT_DIR}/axiom_core.dll")

find_program(CARGO_EXECUTABLE
  NAMES cargo cargo.exe
  HINTS
    "$ENV{CARGO_HOME}/bin"
    "$ENV{USERPROFILE}/.cargo/bin"
    "D:/Rust/.cargo/bin"
)
if(NOT CARGO_EXECUTABLE)
  message(FATAL_ERROR "Cargo executable not found. Install Rust toolchain to build AXIOM Windows.")
endif()

add_custom_target(axiom_rust_build
  COMMAND "${CARGO_EXECUTABLE}" build --release
          --manifest-path "${AXIOM_RUST_MANIFEST}"
          --target "${AXIOM_RUST_TARGET}"
  WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}/../native"
  BYPRODUCTS "${AXIOM_WIN_NATIVE_LIB}" "${AXIOM_CORE_DLL}"
  COMMENT "Building AXIOM Rust workspace (axiom_win_native + axiom_core)"
  VERBATIM
)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
add_executable(${BINARY_NAME} WIN32
  "desktop_bridge.cpp"
  "flutter_window.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

apply_standard_settings(${BINARY_NAME})

target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE
  "${AXIOM_WIN_NATIVE_LIB}"
  "kernel32.lib"
  "dbghelp.lib"
  "dwmapi.lib"
  "wininet.lib"
  "shell32.lib"
  "advapi32.lib"
  "user32.lib"
  "comdlg32.lib"
  "ole32.lib"
  "wtsapi32.lib"
  "gdi32.lib"
  "ws2_32.lib"
  "userenv.lib"
  "bcrypt.lib"
  "ntdll.lib"
  "synchronization.lib"
)
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

add_dependencies(${BINARY_NAME} flutter_assemble axiom_rust_build)
