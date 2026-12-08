cmake_minimum_required(VERSION 3.22)
project(smcpjni C)
add_library(smcpjni SHARED sodium_jni.c)
target_link_libraries(smcpjni dl)
