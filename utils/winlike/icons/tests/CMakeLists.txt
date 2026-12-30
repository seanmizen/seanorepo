cmake_minimum_required(VERSION 3.25)
project(winlike-icons-test LANGUAGES CXX)

# Nothing here goes into a package.
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
add_compile_options(-Wall -Wextra -Wpedantic)
find_package(Qt6 6.8 REQUIRED COMPONENTS Gui)
find_package(KF6IconThemes 6.13 REQUIRED)
find_package(Python3 3.11 REQUIRED COMPONENTS Interpreter)

add_executable(icons-of icons-of.cpp)
target_link_libraries(icons-of PRIVATE Qt6::Gui KF6::IconThemes)

enable_testing()
add_test(NAME icon-sets COMMAND Python3::Interpreter ${CMAKE_CURRENT_SOURCE_DIR}/test_sets.py)
set_tests_properties(icon-sets PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen;ICONS_OF=$<TARGET_FILE:icons-of>")
