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

add_library(addressbar STATIC
  src/addressbar.cpp src/addressrow.cpp src/crumbmenu.cpp src/glyphs.cpp src/location.cpp)
target_include_directories(addressbar PUBLIC src)
target_link_libraries(addressbar PUBLIC Qt6::Widgets KF6::KIOCore KF6::KIOWidgets)

add_executable(addressbar-demo src/demo.cpp)
target_link_libraries(addressbar-demo PRIVATE addressbar)

enable_testing()
add_executable(test-addressbar tests/test-addressbar.cpp)
target_link_libraries(test-addressbar PRIVATE addressbar Qt6::Test)
add_test(NAME addressbar COMMAND test-addressbar)
set_tests_properties(addressbar PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen")
