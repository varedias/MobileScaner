# Dense, portable Ceres build shared by Android and the host regressions.
set(_eigen_config "${CMAKE_CURRENT_BINARY_DIR}/pointtrail-eigen")
file(MAKE_DIRECTORY "${_eigen_config}")
file(WRITE "${_eigen_config}/Eigen3Config.cmake"
    "if(NOT TARGET Eigen3::Eigen)\n  add_library(Eigen3::Eigen INTERFACE IMPORTED)\n  set_target_properties(Eigen3::Eigen PROPERTIES INTERFACE_INCLUDE_DIRECTORIES \"${DEPS}/eigen_headers\")\nendif()\nset(Eigen3_VERSION 3.3.7)\n")
include(CMakePackageConfigHelpers)
write_basic_package_version_file("${_eigen_config}/Eigen3ConfigVersion.cmake"
    VERSION 3.3.7 COMPATIBILITY SameMajorVersion ARCH_INDEPENDENT)
set(Eigen3_DIR "${_eigen_config}" CACHE PATH "Pinned Eigen headers for Ceres" FORCE)

set(MINIGLOG ON CACHE BOOL "" FORCE)
set(MINIGLOG_MAX_LOG_LEVEL 0 CACHE STRING "Suppress Ceres verbose iteration logs" FORCE)
foreach(option GFLAGS SUITESPARSE ACCELERATESPARSE USE_CUDA LAPACK EIGENSPARSE
        SCHUR_SPECIALIZATIONS CUSTOM_BLAS BUILD_TESTING BUILD_EXAMPLES BUILD_BENCHMARKS
        BUILD_DOCUMENTATION BUILD_SHARED_LIBS PROVIDE_UNINSTALL_TARGET)
    set(${option} OFF CACHE BOOL "PointTrail dense Ceres configuration" FORCE)
endforeach()
add_subdirectory("${DEPS}/ceres" "${CMAKE_CURRENT_BINARY_DIR}/ceres" EXCLUDE_FROM_ALL)
if(MINGW)
    # file.cc uses int64_t without its header on the non-MSVC Windows path.
    target_compile_options(ceres_internal PRIVATE -include cstdint)
endif()
if(ANDROID)
    # The debug-signed APK still processes sensor data with an optimized solver.
    target_compile_options(ceres PRIVATE -O2 -g0 -Wno-deprecated-declarations)
endif()
