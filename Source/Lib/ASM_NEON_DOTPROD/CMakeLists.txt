#
# Copyright (c) 2024, Alliance for Open Media. All rights reserved
#
# This source code is subject to the terms of the BSD 2 Clause License and the
# Alliance for Open Media Patent License 1.0. If the BSD 2 Clause License was
# not distributed with this source code in the LICENSE file, you can obtain it
# at www.aomedia.org/license/software. If the Alliance for Open Media Patent
# License 1.0 was not distributed with this source code in the PATENTS file, you
# can obtain it at www.aomedia.org/license/patent.
#

# ASM_NEON_DOTPROD Directory CMakeLists.txt

# Include Encoder Subdirectories

check_both_flags_add(-march=armv8.2-a+dotprod)

add_library(ASM_NEON_DOTPROD OBJECT)
target_sources(
  ASM_NEON_DOTPROD
  PUBLIC aom_convolve8_neon_dotprod.c
  PUBLIC compute_sad_neon_dotprod.c
  PUBLIC convolve_neon_dotprod.c
  PUBLIC corner_match_neon_dotprod.c
  PUBLIC jnt_convolve_neon_dotprod.c
  PUBLIC pic_analysis_neon_dotprod.c
  PUBLIC sad_neon_dotprod.c
  PUBLIC sse_neon_dotprod.c
  PUBLIC temporal_filtering_neon_dotprod.c
  PUBLIC variance_neon_dotprod.c)

target_include_directories(
  ASM_NEON_DOTPROD
  PRIVATE ${PROJECT_SOURCE_DIR}/Source/API/
  PRIVATE ${PROJECT_SOURCE_DIR}/Source/Lib/Codec/
  PRIVATE ${PROJECT_SOURCE_DIR}/Source/Lib/C_DEFAULT/
  PRIVATE ${PROJECT_SOURCE_DIR}/Source/Lib/ASM_NEON/)


# The .S entry points use Linux ELF and little-endian AAPCS64.
if(CMAKE_SYSTEM_NAME STREQUAL "Linux" AND CMAKE_C_COMPILER_ID MATCHES "GNU|Clang")
    include(TestBigEndian)
    test_big_endian(SVT_AV2_BIG_ENDIAN)
    option(SVT_AV2_DOTPROD_ASM "Use hand-written AArch64 motion search and interpolation" ON)
    if(SVT_AV2_DOTPROD_ASM AND NOT SVT_AV2_BIG_ENDIAN AND CMAKE_SIZEOF_VOID_P EQUAL 8)
        target_sources(ASM_NEON_DOTPROD PRIVATE search_dotprod.S interp_dotprod.S warp_dotprod.S dr_idif_dotprod.S convolve2d_dotprod.S)
        target_compile_definitions(ASM_NEON_DOTPROD PRIVATE SVT_AV2_DOTPROD_ASM=1)
        target_compile_definitions(CODEC PRIVATE SVT_AV2_DOTPROD_ASM=1)
        target_compile_definitions(ASM_NEON PRIVATE SVT_AV2_DOTPROD_ASM=1)
        target_sources(ASM_NEON PRIVATE ${PROJECT_SOURCE_DIR}/Source/Lib/ASM_NEON/trellis_decide.S)
    endif()
endif()
