qt_add_executable(test_procreader test_procreader.cpp)
target_link_libraries(test_procreader PRIVATE mm_core Qt6::Test)
add_test(NAME procreader COMMAND ${CMAKE_CURRENT_SOURCE_DIR}/run.sh ${PROJECT_BINARY_DIR} test_procreader)

qt_add_executable(test_actions test_actions.cpp)
target_link_libraries(test_actions PRIVATE mm_core Qt6::Test)
add_test(NAME actions COMMAND ${CMAKE_CURRENT_SOURCE_DIR}/run.sh ${PROJECT_BINARY_DIR} test_actions)

qt_add_executable(test_startup test_startup.cpp)
target_link_libraries(test_startup PRIVATE mm_core Qt6::Test)
add_test(NAME startup COMMAND ${CMAKE_CURRENT_SOURCE_DIR}/run.sh ${PROJECT_BINARY_DIR} test_startup)

qt_add_executable(test_gpu_amd test_gpu_amd.cpp)
target_link_libraries(test_gpu_amd PRIVATE mm_core Qt6::Test)
add_test(NAME gpu_amd COMMAND ${CMAKE_CURRENT_SOURCE_DIR}/run.sh ${PROJECT_BINARY_DIR} test_gpu_amd)

qt_add_executable(test_apps test_apps.cpp)
target_link_libraries(test_apps PRIVATE mm_core Qt6::Test)
add_test(NAME apps COMMAND ${CMAKE_CURRENT_SOURCE_DIR}/run.sh ${PROJECT_BINARY_DIR} test_apps)
