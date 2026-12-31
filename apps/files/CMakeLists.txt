cmake_minimum_required(VERSION 3.27)
project(StarFiles VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE RelWithDebInfo)
endif()

find_package(Qt6 6.8 REQUIRED COMPONENTS Core Gui Quick Qml DBus Concurrent Test)
find_package(KF6KIO REQUIRED)
find_package(KF6Solid REQUIRED)
find_package(KF6Service REQUIRED)
qt_standard_project_setup(REQUIRES 6.8)
# qmlcachegen 6.12 crashes writing AOT statistics for some files; the compiled code is fine without them
set(QT_QML_GENERATE_AOTSTATS OFF)
option(NAKAZORA_PORTABLE "Link no compiled QML code, so the programs need none of Qt's private API" ON)
set(NAKAZORA_QML_OPTIONS)
if(NAKAZORA_PORTABLE)
    set(NAKAZORA_QML_OPTIONS NO_CACHEGEN)
endif()
set(NAKAZORA_VERSION "0.0.0" CACHE STRING "Version the programs report")

# everything that is not UI: file listing, operations, thumbnails, places (no QML in here, so the tests link it too)
add_library(starfiles_core STATIC
    src/dirmodel.cpp
    src/fileops.cpp
    src/trashbin.cpp
    src/thumbs.cpp
    src/places.cpp
    src/opener.cpp
    src/archivemodel.cpp
    src/extractjob.cpp
    src/compressjob.cpp
    src/archiveeditjob.cpp src/unfinished.cpp src/filejob.cpp
    src/nameindex.cpp
    src/iconprovider.cpp
    src/art.cpp
    src/clockstyle.cpp
    src/appservice.cpp
    src/portal.cpp
    src/durations.cpp
    src/thumbstore.cpp
    src/paintedview.cpp
    src/paintedgrid.cpp
    src/paintedphotos.cpp
    src/dirwatch.cpp
    src/paintedlist.cpp
    src/tags.cpp
    src/foldersizes.cpp src/convertjob.cpp src/diskusage.cpp src/treemap.cpp
)
target_include_directories(starfiles_core PUBLIC src)
target_link_libraries(starfiles_core PUBLIC
    Qt6::Core Qt6::Gui Qt6::Quick Qt6::DBus Qt6::Concurrent
    KF6::KIOCore KF6::KIOGui KF6::KIOWidgets KF6::Solid KF6::Service)
set_target_properties(starfiles_core PROPERTIES POSITION_INDEPENDENT_CODE ON)
# the line icons (Tabler Icons, MIT: assets/LICENSE-tabler-icons.txt), cut down to the ones art.cpp names
qt_add_resources(starfiles_core art PREFIX /art BASE assets FILES assets/line-icons.ttf)

qt_add_executable(starfiles src/main.cpp)
set_source_files_properties(qml/Theme.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)
qt_add_qml_module(starfiles
    URI StarFiles
    VERSION 1.0
    QML_FILES
        qml/Main.qml
        qml/Browser.qml
        qml/Chooser.qml
        qml/Theme.qml
        qml/FileGrid.qml
        qml/FileList.qml
        qml/AddressBar.qml
        qml/CommandBar.qml
        qml/Sidebar.qml
        qml/ThisPC.qml
        qml/ContextMenu.qml
        qml/Dialogs.qml
        qml/ArchiveWindow.qml
        qml/ShowCheck.qml
        qml/QuickLook.qml
        qml/CodeColours.qml
        qml/DiskUsage.qml
        qml/FilePhotos.qml
        qml/JobsPanel.qml
        qml/Icon.qml
        qml/Btn.qml
        qml/Scroller.qml
        qml/MouseLayer.qml
        qml/RenameBox.qml
        qml/SoftType.qml
        qml/WheelScroll.qml
    RESOURCE_PREFIX /qt/qml
    ${NAKAZORA_QML_OPTIONS}
)
target_compile_definitions(starfiles PRIVATE NAKAZORA_VERSION="${NAKAZORA_VERSION}")
target_link_libraries(starfiles PRIVATE starfiles_core)
# function names in the stack a stall report prints (STARFILES_FPS)
set_target_properties(starfiles PROPERTIES ENABLE_EXPORTS ON)

# Nakazora View: the light picture/video/song viewer (its own process: a broken video can't take the file manager down)
find_package(PkgConfig REQUIRED)
pkg_check_modules(MPV REQUIRED IMPORTED_TARGET mpv)
qt_add_executable(starview
    src/viewer/main.cpp
    src/viewer/picture.cpp
    src/viewer/mpvitem.cpp
    src/viewer/editor.cpp
)
qt_add_qml_module(starview
    URI StarView
    VERSION 1.0
    QML_FILES
        qml/viewer/LookWindow.qml
        qml/viewer/EditBar.qml
        qml/viewer/CropBox.qml
    RESOURCE_PREFIX /qt/qml
    NO_RESOURCE_TARGET_PATH
    ${NAKAZORA_QML_OPTIONS}
)
target_compile_definitions(starview PRIVATE NAKAZORA_VERSION="${NAKAZORA_VERSION}")
target_include_directories(starview PRIVATE src/viewer)
target_link_libraries(starview PRIVATE Qt6::Gui Qt6::Quick Qt6::Qml Qt6::DBus PkgConfig::MPV)

# what writes edited videos: apart from the viewer, which has to open even when an ffmpeg update breaks this one's link
pkg_check_modules(AV REQUIRED IMPORTED_TARGET libavformat libavcodec libavfilter libavutil libswscale)
add_executable(starview-save src/viewer/saver.cpp)
target_link_libraries(starview-save PRIVATE PkgConfig::AV)
add_dependencies(starview starview-save)

enable_testing()
add_subdirectory(tests)
install(TARGETS starfiles starview starview-save RUNTIME DESTINATION bin)
