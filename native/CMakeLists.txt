# 3.25 for add_subdirectory(SYSTEM): warnings are reported for this extension's code only.
cmake_minimum_required(VERSION 3.25)

project(CrowdySDKGodot LANGUAGES CXX)

# =============================================================================
# Inputs
# =============================================================================

set(CROWDYCPP_DIR "${CMAKE_CURRENT_SOURCE_DIR}/third_party/crowdycpp" CACHE PATH "CrowdyCPP source directory")
set(GODOT_CPP_DIR "${CMAKE_CURRENT_SOURCE_DIR}/third_party/godotcpp" CACHE PATH "godot-cpp source directory")
set(CROWDY_SDK_OUTPUT_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../addons/crowdy_sdk/bin" CACHE PATH
    "Where the extension library and the libraries it loads are placed")

# Keep in sync with compatibility_minimum in addons/crowdy_sdk/crowdy_sdk.gdextension.
set(GODOTCPP_API_VERSION "4.7" CACHE STRING "Godot API version the extension is built against")

foreach(dependency_dir IN ITEMS "${CROWDYCPP_DIR}" "${GODOT_CPP_DIR}")
    if(NOT EXISTS "${dependency_dir}/CMakeLists.txt")
        message(FATAL_ERROR "Missing ${dependency_dir}. Run: git submodule update --init --recursive")
    endif()
endforeach()

# =============================================================================
# Dependencies
# =============================================================================

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

# Static libraries linked into a shared one need it on Linux; CrowdyCPP does not set it itself.
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

# Every library linked into the extension must use the same C runtime. vcpkg's x64-windows
# libcurl and OpenSSL use the dynamic one, and godot-cpp defaults to the static one. On Linux
# godot-cpp's default stays: libstdc++ linked in, so a player's system needs no matching version.
if(WIN32)
    set(GODOTCPP_USE_STATIC_CPP OFF CACHE BOOL "" FORCE)
endif()

# Only the CrowdyCPP library itself.
set(CROWDY_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(CROWDY_BUILD_E2E OFF CACHE BOOL "" FORCE)
set(CROWDY_BUILD_BENCHMARKS OFF CACHE BOOL "" FORCE)
set(CROWDY_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
# Voice chat encodes Opus: CrowdyCPP's libopus wrapper, with libopus from vcpkg.
set(CROWDY_WITH_OPUS ON CACHE BOOL "" FORCE)

add_subdirectory("${GODOT_CPP_DIR}" godot-cpp EXCLUDE_FROM_ALL SYSTEM)
add_subdirectory("${CROWDYCPP_DIR}" crowdycpp EXCLUDE_FROM_ALL SYSTEM)

# =============================================================================
# Extension
# =============================================================================

# Sources are grouped like CrowdyCPP's: core/ (shared by every class), domains/ (GraphQL
# domains), session/ (the realtime session), media/ (voice), kit/ (the Game Kit) and studio/
# (Crowdy Studio, editor only).
add_library(crowdy_sdk SHARED
    src/register_types.cpp
    src/core/client_config.cpp
    src/core/conversions.cpp
    src/core/crowdy_request.cpp
    src/core/crowdy_result.cpp
    src/domains/crowdy_app_token.cpp
    src/domains/crowdy_identity.cpp
    src/domains/crowdy_safety.cpp
    src/session/async_host_election.cpp
    src/session/crowdy_game_session.cpp
    src/media/voice_chat.cpp
    src/kit/crowdy_hub_topic.cpp
    src/kit/crowdy_kit.cpp
    src/kit/crowdy_kit_session.cpp
    src/kit/crowdy_leaderboard.cpp
    src/kit/crowdy_match_queue.cpp
    src/kit/crowdy_ratings.cpp
    src/kit/crowdy_room.cpp
    src/kit/crowdy_room_directory.cpp
    src/studio/crowdy_admin.cpp
    src/studio/parallel_transport.cpp
    src/studio/session_file_store.cpp
)

# Includes name the folder from src/: #include "core/conversions.h".
target_include_directories(crowdy_sdk PRIVATE src)

# The class reference the Godot editor shows (F1), compiled into the library from doc_classes/.
# Release export templates never show it, so they leave it out, as godot-cpp's own test does.
if(GODOTCPP_TARGET MATCHES "editor|template_debug")
    # godot-cpp's target_doc_sources() runs its Python generator with this scope's interpreter.
    find_package(Python3 3.4 REQUIRED)
    file(GLOB doc_class_files CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/doc_classes/*.xml")
    target_doc_sources(crowdy_sdk "${doc_class_files}")
endif()

target_link_libraries(crowdy_sdk PRIVATE godot::cpp crowdy)
if(WIN32)
    # DPAPI, which encrypts the Studio session (src/studio/session_file_store.cpp).
    target_link_libraries(crowdy_sdk PRIVATE crypt32)
elseif(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    # vcpkg's x64-linux libcurl, OpenSSL and libopus are linked in. Their symbols stay private, so
    # they never mix with another copy of those libraries in the game's process.
    target_link_options(crowdy_sdk PRIVATE -Wl,--exclude-libs,ALL)
endif()

if(MSVC)
    target_compile_options(crowdy_sdk PRIVATE /W4 /permissive- /utf-8)
else()
    target_compile_options(crowdy_sdk PRIVATE -Wall -Wextra)
endif()

# Named the way Godot names extension binaries: <name>.<platform>.<arch>.
string(TOLOWER "${CMAKE_SYSTEM_NAME}" platform_name)
if(CMAKE_SIZEOF_VOID_P EQUAL 8)
    set(arch_name "x86_64")
else()
    set(arch_name "x86_32")
endif()

set_target_properties(crowdy_sdk PROPERTIES
    PREFIX ""
    OUTPUT_NAME "crowdy_sdk.${platform_name}.${arch_name}"
    # The generator expression stops multi-config generators adding a Release/ subfolder.
    RUNTIME_OUTPUT_DIRECTORY "$<1:${CROWDY_SDK_OUTPUT_DIR}>"
    LIBRARY_OUTPUT_DIRECTORY "$<1:${CROWDY_SDK_OUTPUT_DIR}>"
    ARCHIVE_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/lib"
    PDB_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/pdb"
)

# The libraries the extension loads at run time (libcurl, OpenSSL, libopus and theirs) go next to it,
# where Windows finds them. addons/crowdy_sdk/crowdy_sdk.gdextension lists them for exports.
if(WIN32)
    add_custom_command(TARGET crowdy_sdk POST_BUILD
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different
            "$<TARGET_RUNTIME_DLLS:crowdy_sdk>" "${CROWDY_SDK_OUTPUT_DIR}"
        COMMAND_EXPAND_LISTS
        VERBATIM
    )
endif()
