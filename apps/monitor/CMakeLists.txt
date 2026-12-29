cmake_minimum_required(VERSION 3.27)
project(NakazoraMonitor LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE RelWithDebInfo)
endif()

find_package(Qt6 6.8 REQUIRED COMPONENTS Core Gui Quick Qml QuickControls2 Svg DBus Test)
qt_standard_project_setup(REQUIRES 6.8)
# qmlcachegen 6.12 crashes writing AOT statistics for some files; the compiled code is fine without them
set(QT_QML_GENERATE_AOTSTATS OFF)
option(NAKAZORA_PORTABLE "Link no compiled QML code, so the programs need none of Qt's private API" ON)
set(NAKAZORA_QML_OPTIONS)
if(NAKAZORA_PORTABLE)
    set(NAKAZORA_QML_OPTIONS NO_CACHEGEN)
endif()
set(NAKAZORA_VERSION "0.0.0" CACHE STRING "Version the programs report")

# everything that is not UI, so the tests can link it
add_library(mm_core STATIC
    src/procreader.cpp
    src/netproc.cpp
    src/gpu.cpp
    src/gpu_amd.cpp
    src/gpu_nvidia.cpp
    src/apps.cpp
    src/sampler.cpp
    src/processmodel.cpp
    src/perfdata.cpp
    src/actions.cpp
    src/history.cpp
    src/startup.cpp
    src/services.cpp
)
target_include_directories(mm_core PUBLIC src)
target_link_libraries(mm_core PUBLIC Qt6::Core Qt6::Gui Qt6::DBus ${CMAKE_DL_LIBS})

qt_add_executable(nakazora-monitor src/main.cpp src/graph.cpp src/iconprovider.cpp)
set_source_files_properties(qml/Theme.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)
qt_add_qml_module(nakazora-monitor
    URI NakazoraMonitor
    VERSION 1.0
    QML_FILES
        qml/Main.qml
        qml/Theme.qml
        qml/TitleBar.qml
        qml/NavRail.qml
        qml/CommandBar.qml
        qml/CmdButton.qml
        qml/DataTable.qml
        qml/PopupMenu.qml
        qml/Dialogs.qml
        qml/ProcessesPage.qml
        qml/PerformancePage.qml
        qml/PerfDetail.qml
        qml/AppHistoryPage.qml
        qml/StartupPage.qml
        qml/UsersPage.qml
        qml/DetailsPage.qml
        qml/ServicesPage.qml
        qml/SettingsPage.qml
    ${NAKAZORA_QML_OPTIONS}
)
target_compile_definitions(nakazora-monitor PRIVATE NAKAZORA_VERSION="${NAKAZORA_VERSION}")
file(GLOB MM_ICONS RELATIVE ${CMAKE_CURRENT_SOURCE_DIR} assets/icons/*.svg)
foreach(f ${MM_ICONS})
    get_filename_component(n ${f} NAME)
    set_source_files_properties(${f} PROPERTIES QT_RESOURCE_ALIAS icons/${n})
endforeach()
qt_add_resources(nakazora-monitor assets
    PREFIX /
    FILES ${MM_ICONS}
)
foreach(f selawk selawksb selawkb selawkl)
    set_source_files_properties(assets/fonts/${f}.ttf PROPERTIES QT_RESOURCE_ALIAS fonts/${f}.ttf)
endforeach()
foreach(n 16 32 48 256)
    set_source_files_properties(packaging/icons/${n}.png PROPERTIES QT_RESOURCE_ALIAS icon-${n}.png)
endforeach()
qt_add_resources(nakazora-monitor fonts
    PREFIX /
    FILES assets/fonts/selawk.ttf assets/fonts/selawksb.ttf assets/fonts/selawkb.ttf assets/fonts/selawkl.ttf
        packaging/icons/16.png packaging/icons/32.png packaging/icons/48.png packaging/icons/256.png
)
target_link_libraries(nakazora-monitor PRIVATE mm_core Qt6::Quick Qt6::Qml Qt6::QuickControls2 Qt6::Svg)

enable_testing()
add_subdirectory(tests)
