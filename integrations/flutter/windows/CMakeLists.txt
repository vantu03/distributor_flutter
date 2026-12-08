cmake_minimum_required(VERSION 3.14)

set(PROJECT_NAME "velopack_desktop")
project(${PROJECT_NAME} LANGUAGES CXX)

set(PLUGIN_NAME "velopack_desktop_plugin")

add_library(${PLUGIN_NAME} SHARED
  "include/velopack_desktop/velopack_desktop_plugin_c_api.h"
  "velopack_desktop_plugin.cpp"
)

apply_standard_settings(${PLUGIN_NAME})

set_target_properties(${PLUGIN_NAME} PROPERTIES
  CXX_VISIBILITY_PRESET hidden
)
target_compile_features(${PLUGIN_NAME} PRIVATE cxx_std_17)
target_compile_definitions(${PLUGIN_NAME} PRIVATE
  FLUTTER_PLUGIN_IMPL
  NOMINMAX
)
target_include_directories(${PLUGIN_NAME}
  INTERFACE
    "${CMAKE_CURRENT_SOURCE_DIR}/include"
  PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/include"
)
target_link_libraries(${PLUGIN_NAME} PRIVATE
  flutter
  flutter_wrapper_plugin
)

add_library(velopack_desktop_startup OBJECT
  "velopack_startup_hook.cpp"
)
apply_standard_settings(velopack_desktop_startup)
target_compile_features(velopack_desktop_startup PRIVATE cxx_std_17)
target_compile_definitions(velopack_desktop_startup PRIVATE NOMINMAX)
target_link_libraries(${PLUGIN_NAME} INTERFACE velopack_desktop_startup)

set(velopack_desktop_bundled_libraries
  ""
  PARENT_SCOPE
)
