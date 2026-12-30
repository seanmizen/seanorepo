cmake_minimum_required(VERSION 3.25)
project(winlike-taskbar VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
add_compile_options(-Wall -Wextra -Wpedantic)

find_package(Qt6 6.8 REQUIRED COMPONENTS Widgets Test)
find_package(KF6Config 6.13 REQUIRED)
find_package(KF6CoreAddons 6.13 REQUIRED)
find_package(KF6KIO 6.13 REQUIRED)
find_package(KF6Service 6.13 REQUIRED)
find_package(KF6WindowSystem 6.13 REQUIRED)
find_package(Plasma 6.3 REQUIRED)

add_library(binlink STATIC binlink.cpp binlink.h)
target_link_libraries(binlink PUBLIC Qt6::Core)
set_target_properties(binlink PROPERTIES POSITION_INDEPENDENT_CODE ON)

# Plasma looks for these plugins in <plugin path>/plasma/containmentactions. The
# name of the file is the name in the settings.
set(DIR plasma/containmentactions)
add_library(taskbarmenu MODULE taskbarmenu.cpp taskbarmenu.h)
target_link_libraries(taskbarmenu PRIVATE binlink Qt6::Widgets KF6::ConfigCore KF6::CoreAddons KF6::KIOGui KF6::Service KF6::WindowSystem Plasma::Plasma)
set_target_properties(taskbarmenu PROPERTIES PREFIX "" OUTPUT_NAME winlike.taskbarmenu LIBRARY_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/${DIR})
get_target_property(QMAKE Qt6::qmake IMPORTED_LOCATION)
execute_process(COMMAND ${QMAKE} -query QT_INSTALL_PLUGINS OUTPUT_VARIABLE PLUGINS OUTPUT_STRIP_TRAILING_WHITESPACE)
install(TARGETS taskbarmenu DESTINATION ${PLUGINS}/${DIR})
# Plasma finds this only in the folder of its shell. The same folder in the home of a
# user hides the shell, and then no taskbar starts.
install(FILES edges.js DESTINATION share/plasma/shells/org.kde.plasma.desktop/contents/updates RENAME winlike-edges.js)

enable_testing()
# A menu in place of the one of KDE, so that the test knows its entries.
add_library(fakemenu MODULE fakemenu.cpp)
target_link_libraries(fakemenu PRIVATE KF6::ConfigCore KF6::CoreAddons Qt6::Widgets Plasma::Plasma)
set_target_properties(fakemenu PROPERTIES PREFIX "" OUTPUT_NAME org.kde.contextmenu LIBRARY_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/${DIR})
add_executable(test-taskbar test-taskbar.cpp)
target_link_libraries(test-taskbar PRIVATE binlink KF6::ConfigCore Plasma::Plasma Qt6::Widgets Qt6::Test)
add_dependencies(test-taskbar taskbarmenu fakemenu)
add_test(NAME taskbar COMMAND test-taskbar)
set_tests_properties(taskbar PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_PLUGIN_PATH=${CMAKE_BINARY_DIR}")
