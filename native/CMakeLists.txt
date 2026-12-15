# nxjs: QuickJS-ng (the copy nx2-flow's menu builds, from its third_party/quickjs) and a small C side for the layout
# editor, which runs a style's layout.js as the console does. Built as a shared library beside the program.
cmake_minimum_required(VERSION 3.14)
project(nxjs LANGUAGES C)

add_library(nxjs SHARED
  nxjs.c
  quickjs/quickjs.c
  quickjs/libregexp.c
  quickjs/libunicode.c
  quickjs/dtoa.c
)
set_target_properties(nxjs PROPERTIES C_STANDARD 11 C_STANDARD_REQUIRED ON C_VISIBILITY_PRESET hidden)
target_compile_definitions(nxjs PRIVATE _GNU_SOURCE)
if(MSVC)
  # (QuickJS-ng's own build for MSVC: C11 atomics, and its many narrowing conversions not warned of)
  target_compile_options(nxjs PRIVATE /std:c11 /experimental:c11atomics /W1 /wd4244 /wd4267 /wd4146 /wd4018)
  target_compile_definitions(nxjs PRIVATE _CRT_SECURE_NO_WARNINGS WIN32_LEAN_AND_MEAN)
else()
  target_compile_options(nxjs PRIVATE -O2 -w)
  find_library(MATH m)
  if(MATH)
    target_link_libraries(nxjs PRIVATE ${MATH})
  endif()
  find_package(Threads)
  if(Threads_FOUND)
    target_link_libraries(nxjs PRIVATE Threads::Threads)
  endif()
endif()
