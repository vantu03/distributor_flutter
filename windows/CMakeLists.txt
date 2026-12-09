cmake_minimum_required(VERSION 3.14)

set(PROJECT_NAME "distributor_flutter")
project(${PROJECT_NAME} LANGUAGES CXX)

set(PLUGIN_NAME "distributor_flutter_plugin")

add_library(${PLUGIN_NAME} SHARED
  "include/distributor_flutter/distributor_flutter_plugin_c_api.h"
  "distributor_flutter_plugin.cpp"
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

add_library(distributor_flutter_startup OBJECT
  "distributor_startup_hook.cpp"
)
apply_standard_settings(distributor_flutter_startup)
target_compile_features(distributor_flutter_startup PRIVATE cxx_std_17)
target_compile_definitions(distributor_flutter_startup PRIVATE NOMINMAX)
# Put the constructor object into the runner's executable. An object library
# in INTERFACE_LINK_LIBRARIES alone propagates only its usage requirements.
target_sources(${PLUGIN_NAME} INTERFACE $<TARGET_OBJECTS:distributor_flutter_startup>)

set(distributor_flutter_bundled_libraries
  ""
  PARENT_SCOPE
)
