cmake_minimum_required(VERSION 3.21)

project(AirMeshServerDesktop VERSION 1.4.1 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Core Gui Widgets Quick QuickControls2 Network)

qt_standard_project_setup(REQUIRES 6.5)

find_package(Qt6 6.5 REQUIRED COMPONENTS Qml)

# Theme tokens are generated at build time from qml/theme.js. Compiling them in removes the
# runtime resource lookup that could silently fail and leave the UI unable to bind.
set(AIRMESH_THEME_HEADER ${CMAKE_CURRENT_BINARY_DIR}/generated/ThemeTokens.h)
add_custom_command(
    OUTPUT ${AIRMESH_THEME_HEADER}
    COMMAND ${CMAKE_COMMAND} -E make_directory ${CMAKE_CURRENT_BINARY_DIR}/generated
    COMMAND node ${CMAKE_CURRENT_SOURCE_DIR}/../scripts/generate-theme-header.js
    DEPENDS ${CMAKE_CURRENT_SOURCE_DIR}/qml/theme.js
            ${CMAKE_CURRENT_SOURCE_DIR}/../scripts/generate-theme-header.js
    COMMENT "Generating ThemeTokens.h from qml/theme.js"
    VERBATIM
)
add_custom_target(airmesh-theme-tokens DEPENDS ${AIRMESH_THEME_HEADER})

qt_add_executable(airmesh-server-desktop
    ${AIRMESH_THEME_HEADER}
    src/main.cpp
    src/IpcClient.h
    src/IpcClient.cpp
    src/ServiceController.h
    src/ServiceController.cpp
    src/DashboardBackend.h
    src/DashboardBackend.cpp
)

target_include_directories(airmesh-server-desktop PRIVATE ${CMAKE_CURRENT_BINARY_DIR}/generated)
add_dependencies(airmesh-server-desktop airmesh-theme-tokens)

if(WIN32)
    # Icon-only resource: embeds the AirMesh app icon. It must not contain a manifest (see C1010001).
    target_sources(airmesh-server-desktop PRIVATE airmesh-server-desktop.rc)

    # MSVC/Qt already emits the executable manifest resource. Supply the custom
    # elevation manifest as the linker input instead of compiling a second RT_MANIFEST.
    target_link_options(airmesh-server-desktop PRIVATE
        "/MANIFEST:EMBED"
        "/MANIFESTINPUT:${CMAKE_CURRENT_SOURCE_DIR}/airmesh-server-desktop.manifest"
        # Keep the linker's generated elevation snippet identical to the input manifest;
        # otherwise mt.exe fails with C1010001 (conflicting "level" values).
        "/MANIFESTUAC:level='requireAdministrator' uiAccess='false'"
    )
    add_subdirectory(service)

endif()

qt_add_qml_module(airmesh-server-desktop
    URI AirMeshDesktop
    VERSION 1.0
    QML_FILES
        qml/Main.qml
        qml/theme.js
        qml/FirstRunSetupDialog.qml
        qml/components/AppButton.qml
        qml/components/BrandMark.qml
        qml/components/Icon.qml
        qml/components/LabeledField.qml
        qml/components/NavRail.qml
        qml/components/StatCard.qml
        qml/components/StatusBadge.qml
        qml/components/SectionHeader.qml
        qml/views/OverviewView.qml
        qml/views/NodesView.qml
        qml/views/DevicesSessionsView.qml
        qml/views/NetworkView.qml
        qml/views/ActivityLogsView.qml
        qml/views/SecurityView.qml
        qml/views/BackupsDatabaseView.qml
        qml/views/SettingsUpdatesView.qml
)

qt_add_resources(airmesh-server-desktop "desktop_icons"
    PREFIX "/icons"
    BASE "resources"
    FILES
        resources/app-icon.png
        resources/airmesh-mark.png
)

set_target_properties(airmesh-server-desktop PROPERTIES
    MACOSX_BUNDLE TRUE
    MACOSX_BUNDLE_GUI_IDENTIFIER com.airmesh.server.desktop
    MACOSX_BUNDLE_BUNDLE_NAME "AirMesh Server"
    MACOSX_BUNDLE_BUNDLE_VERSION ${PROJECT_VERSION}
    MACOSX_BUNDLE_SHORT_VERSION_STRING ${PROJECT_VERSION_MAJOR}.${PROJECT_VERSION_MINOR}
    WIN32_EXECUTABLE TRUE
)

if(UNIX AND NOT APPLE)
    set_target_properties(airmesh-server-desktop PROPERTIES
        BUILD_WITH_INSTALL_RPATH TRUE
        INSTALL_RPATH "$ORIGIN/lib"
    )
endif()

target_link_libraries(airmesh-server-desktop PRIVATE
    Qt6::Core
    Qt6::Gui
    Qt6::Widgets
    Qt6::Quick
    Qt6::QuickControls2
    Qt6::Network
)

# Headless QML smoke test: instantiates every screen against a stub backend so a broken
# binding fails CI rather than shipping. Built only when the toolchain is available.
option(AIRMESH_BUILD_QML_SMOKE "Build the offscreen QML smoke test" OFF)

if(AIRMESH_BUILD_QML_SMOKE)
    qt_add_executable(airmesh-qml-smoke
        tests/qml_smoke_main.cpp
    )
    set_target_properties(airmesh-qml-smoke PROPERTIES AUTOMOC ON)
    target_link_libraries(airmesh-qml-smoke PRIVATE
        Qt6::Core
        Qt6::Gui
        Qt6::Qml
        Qt6::Quick
        Qt6::QuickControls2
    )
    target_compile_definitions(airmesh-qml-smoke PRIVATE
        AIRMESH_QML_DIR="${CMAKE_CURRENT_SOURCE_DIR}/qml"
    )
    target_include_directories(airmesh-qml-smoke PRIVATE ${CMAKE_CURRENT_BINARY_DIR}/generated)
    add_dependencies(airmesh-qml-smoke airmesh-theme-tokens)
endif()

install(TARGETS airmesh-server-desktop
    BUNDLE DESTINATION .
    RUNTIME DESTINATION bin
)
