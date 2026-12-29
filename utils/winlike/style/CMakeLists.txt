cmake_minimum_required(VERSION 3.25)
project(winlike-style VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
add_compile_options(-Wall -Wextra -Wpedantic)

find_package(Qt6 6.8 REQUIRED COMPONENTS Widgets Test)
find_package(KF6WindowSystem 6.13 REQUIRED)

add_library(winlike MODULE winlikestyle.cpp winlikestyle.h)
target_link_libraries(winlike PRIVATE Qt6::Widgets KF6::WindowSystem)
# Qt looks for styles in <plugin path>/styles.
set_target_properties(winlike PROPERTIES PREFIX "" LIBRARY_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/styles)
get_target_property(QMAKE Qt6::qmake IMPORTED_LOCATION)
execute_process(COMMAND ${QMAKE} -query QT_INSTALL_PLUGINS OUTPUT_VARIABLE PLUGINS OUTPUT_STRIP_TRAILING_WHITESPACE)
install(TARGETS winlike DESTINATION ${PLUGINS}/styles)

enable_testing()
add_executable(test-style test-style.cpp)
target_link_libraries(test-style PRIVATE Qt6::Widgets Qt6::Test)
add_dependencies(test-style winlike)
add_test(NAME style COMMAND test-style)
set_tests_properties(style PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_PLUGIN_PATH=${CMAKE_BINARY_DIR}")
