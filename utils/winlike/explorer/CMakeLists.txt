cmake_minimum_required(VERSION 3.25)
project(winlike-explorer VERSION 0.1.0 LANGUAGES CXX)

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
find_package(KF6WindowSystem 6.13 REQUIRED)

add_library(explorer STATIC
  src/addressbar.cpp src/addressrow.cpp src/crumbmenu.cpp src/filelist.cpp src/folderview.cpp
  src/glyphs.cpp src/location.cpp src/mainwindow.cpp src/navpane.cpp src/results.cpp src/search.cpp src/titlebar.cpp
  src/commands.h)
target_include_directories(explorer PUBLIC src)
target_link_libraries(explorer PUBLIC Qt6::Widgets KF6::KIOCore KF6::KIOGui KF6::KIOWidgets KF6::KIOFileWidgets KF6::WindowSystem)

add_executable(winlike-explorer src/main.cpp)
target_link_libraries(winlike-explorer PRIVATE explorer)

include(GNUInstallDirs)
install(TARGETS winlike-explorer)
install(FILES data/winlike-explorer.desktop DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)
install(FILES data/winlike-explorer.svg DESTINATION ${CMAKE_INSTALL_DATADIR}/icons/hicolor/scalable/apps)

enable_testing()
foreach(t addressbar search window)
  add_executable(test-${t} tests/test-${t}.cpp)
  target_link_libraries(test-${t} PRIVATE explorer Qt6::Test)
  add_test(NAME ${t} COMMAND test-${t})
  set_tests_properties(${t} PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen")
endforeach()
