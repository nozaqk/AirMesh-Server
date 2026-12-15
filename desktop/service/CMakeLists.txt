cmake_minimum_required(VERSION 3.21)
project(AirMeshWindowsService LANGUAGES CXX)
add_executable(AirMeshServer win_service_host.cpp)
set_target_properties(AirMeshServer PROPERTIES
    CXX_STANDARD 17
    CXX_STANDARD_REQUIRED YES
    AUTOMOC OFF
    MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>"
)
target_link_options(AirMeshServer PRIVATE "/MANIFEST:EMBED" "/MANIFESTUAC:level='asInvoker' uiAccess='false'")
target_link_libraries(AirMeshServer PRIVATE advapi32 bcrypt shell32)
