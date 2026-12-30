cmake_minimum_required(VERSION 3.25)
project(sexplorer VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
option(SANITIZE "Build with the address and undefined behaviour sanitizers" OFF)
if(SANITIZE)
  add_compile_options(-fsanitize=address,undefined -fno-omit-frame-pointer)
  add_link_options(-fsanitize=address,undefined)
endif()
add_compile_options(-Wall -Wextra -Wpedantic)

# Only public, stable libraries: Qt 6 and KDE Frameworks 6. Never Plasma or
# Dolphin libraries, because they do not promise a stable interface.
find_package(Qt6 6.8 REQUIRED COMPONENTS Widgets Test)
find_package(KF6KIO 6.13 REQUIRED)
find_package(KF6Solid 6.13 REQUIRED)
find_package(KF6WindowSystem 6.13 REQUIRED)

# Three parts (.claude/rules/winlike.md). The first two link Qt only, so a KDE
# header does not compile there. The test `boundary` finds the rest.
add_library(explorer-files STATIC src/files/files.cpp src/files/location.cpp src/files/files.h src/files/task.h)
target_include_directories(explorer-files PUBLIC src/files)
target_link_libraries(explorer-files PUBLIC Qt6::Gui)

add_library(explorer-ui STATIC
  src/ui/access.cpp src/ui/access.h src/ui/addressbar.cpp src/ui/addressrow.cpp src/ui/columns.cpp src/ui/conflictdialog.cpp src/ui/crumbmenu.cpp src/ui/details.cpp
  src/ui/draglabel.cpp src/ui/filelist.cpp src/ui/filetable.cpp src/ui/folderview.cpp src/ui/glyphs.cpp src/ui/helddrag.cpp src/ui/historylist.cpp src/ui/mainwindow.cpp
  src/ui/navpane.cpp src/ui/options.cpp src/ui/partbutton.cpp src/ui/results.cpp
  src/ui/search.cpp src/ui/selectionbox.cpp src/ui/statusbar.cpp src/ui/titlebar.cpp src/ui/viewlayout.cpp src/ui/commands.h)
target_include_directories(explorer-ui PUBLIC src/ui)
target_link_libraries(explorer-ui PUBLIC explorer-files Qt6::Widgets)

add_library(explorer-kde STATIC
  src/kde/asking.cpp src/kde/bin.cpp src/kde/disks.cpp src/kde/guard.cpp src/kde/jobs.cpp src/kde/kdefiles.cpp src/kde/links.cpp src/kde/paths.cpp src/kde/places.cpp src/kde/reader.cpp src/kde/ripgrep.cpp src/kde/shadow.cpp src/kde/thumbnails.cpp)
target_include_directories(explorer-kde PUBLIC src/kde)
target_link_libraries(explorer-kde PUBLIC explorer-files
  PRIVATE Qt6::Widgets KF6::KIOCore KF6::KIOGui KF6::KIOWidgets KF6::KIOFileWidgets KF6::Solid KF6::WindowSystem)

add_executable(sexplorer src/main.cpp)
target_link_libraries(sexplorer PRIVATE explorer-ui explorer-kde)

include(GNUInstallDirs)
install(TARGETS sexplorer)
install(FILES data/sexplorer.desktop DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)
install(FILES data/sexplorer.svg DESTINATION ${CMAKE_INSTALL_DATADIR}/icons/hicolor/scalable/apps)

enable_testing()
# The user interface with the real files of KDE, and KDE alone.
foreach(t addressbar search window kde hostile disks)
  add_executable(test-${t} tests/test-${t}.cpp)
  target_link_libraries(test-${t} PRIVATE explorer-ui explorer-kde Qt6::Test)
endforeach()
target_link_libraries(test-kde PRIVATE KF6::KIOGui) # to find which thumbnails KDE can make
target_link_libraries(test-window PRIVATE KF6::KIOWidgets) # to find its Properties dialog
# The user interface with files in memory and the paths of Windows. No KDE.
add_executable(test-memory tests/test-memory.cpp tests/memoryfiles.cpp tests/memoryfiles.h)
target_link_libraries(test-memory PRIVATE explorer-ui Qt6::Test)
# Measures, does not test. Not in ctest.
add_executable(bench-lists EXCLUDE_FROM_ALL tests/bench-lists.cpp)
target_link_libraries(bench-lists PRIVATE explorer-ui explorer-kde)
add_executable(test-lists tests/test-lists.cpp tests/memoryfiles.cpp tests/memoryfiles.h)
target_link_libraries(test-lists PRIVATE explorer-ui Qt6::Test)
# What stops the window. slowdisk.cpp replaces functions of the C library, so the
# libraries must find them in the program.
add_executable(test-freeze tests/test-freeze.cpp tests/freeze.h tests/slowdisk.cpp tests/slowdisk.h)
target_link_libraries(test-freeze PRIVATE explorer-ui explorer-kde Qt6::Test ${CMAKE_DL_LIBS})
set_target_properties(test-freeze PROPERTIES ENABLE_EXPORTS ON)
add_executable(test-places tests/test-places.cpp tests/freeze.h tests/slowdisk.cpp tests/slowdisk.h)
target_link_libraries(test-places PRIVATE explorer-ui explorer-kde Qt6::Test ${CMAKE_DL_LIBS})
set_target_properties(test-places PROPERTIES ENABLE_EXPORTS ON)
add_executable(test-keys tests/test-keys.cpp tests/memoryfiles.cpp tests/memoryfiles.h)
target_link_libraries(test-keys PRIVATE explorer-ui Qt6::Test)
add_executable(test-freeze-memory tests/test-freeze-memory.cpp tests/freeze.h tests/memoryfiles.cpp tests/memoryfiles.h)
target_link_libraries(test-freeze-memory PRIVATE explorer-ui Qt6::Test)
add_executable(test-boundary tests/test-boundary.cpp)
target_compile_definitions(test-boundary PRIVATE SOURCES="${CMAKE_CURRENT_SOURCE_DIR}/src")
target_link_libraries(test-boundary PRIVATE Qt6::Test)
foreach(t addressbar search window kde hostile disks memory keys lists boundary freeze freeze-memory places)
  add_test(NAME ${t} COMMAND test-${t})
  set_tests_properties(${t} PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen")
endforeach()
# These measure time, so nothing runs next to them.
set_tests_properties(freeze freeze-memory places PROPERTIES RUN_SERIAL ON)
