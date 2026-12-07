# Compare's side-by-side diff view, read-only, shows a commit's changed files.
set(_history_diff_sources
  ../Compare/src/CompareDiffView.mm ../Compare/src/compare_tree.mm ../Compare/src/compare_diff.mm
  ../Compare/src/compare_transfer.mm ../Compare/src/compare_syntax.mm ../Compare/src/CompareLanguage.mm)
set(_history_diff_libraries bundles file lsp parse plist theme xdiff)
add_executable(History MACOSX_BUNDLE src/main.mm src/HistoryWindowController.mm src/git_repository.mm src/git_parse.cc src/HistoryLogStream.mm src/history_graph.cc src/history_filter.cc src/HistoryModel.mm src/HistoryGraphView.mm src/HistorySidebar.mm src/HistoryCommitView.mm src/HistoryActions.mm ${_history_diff_sources})
# The app icon: the TextMate flower with a vertical commit graph (resources/make_icon.swift draws it).
set(_history_icon "${CMAKE_CURRENT_SOURCE_DIR}/resources/History.icns")
target_sources(History PRIVATE "${_history_icon}")
set_source_files_properties("${_history_icon}" PROPERTIES MACOSX_PACKAGE_LOCATION "Resources")
set_property(TARGET History APPEND PROPERTY LINK_DEPENDS "${_history_icon}")
# OakSystem, Preferences and settings: TextMate's support folder and settings,
# as Compare uses them, so Git is found as TextMate finds it (TM_GIT).
target_link_libraries(History PRIVATE
  OakSystem Preferences io ns scm settings text ${_history_diff_libraries}
  ${TEXTMATE_DEBUG_LIBS} "-framework Cocoa")
set_target_properties(History PROPERTIES
  OUTPUT_NAME "History"
  MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/Info.plist"
  BUILD_RPATH "@executable_path/../../../../Frameworks;${CMAKE_BINARY_DIR}/lib"
  INSTALL_RPATH "@executable_path/../../../../Frameworks")
# Ad-hoc signatures have no Team ID, so the hardened runtime would refuse the
# build's dylibs. Same rule as Compare and ThemeEditor.
if(CS_IDENTITY STREQUAL "-")
  set(HISTORY_DISABLE_LIBRARY_VALIDATION true)
else()
  set(HISTORY_DISABLE_LIBRARY_VALIDATION false)
endif()
if(CMAKE_BUILD_TYPE STREQUAL "Debug")
  set(CS_GET_TASK_ALLOW true)
else()
  set(CS_GET_TASK_ALLOW false)
endif()
configure_file(Entitlements.plist ${CMAKE_CURRENT_BINARY_DIR}/Entitlements.plist)
set_property(TARGET History APPEND PROPERTY LINK_DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/Entitlements.plist")
textmate_codesign(History "${CS_IDENTITY}"
  ENTITLEMENTS "${CMAKE_CURRENT_BINARY_DIR}/Entitlements.plist")

add_executable(tm-history src/launcher.mm)
target_link_libraries(tm-history PRIVATE "-framework AppKit")

if(BUILD_TESTING)
  set(_url_runner "${CMAKE_CURRENT_BINARY_DIR}/url_test_runner.mm")
  add_custom_command(OUTPUT "${_url_runner}"
    COMMAND "${CMAKE_SOURCE_DIR}/bin/gen_test" "${CMAKE_CURRENT_SOURCE_DIR}/tests/t_history_url.mm" > "${_url_runner}"
    DEPENDS tests/t_history_url.mm src/history_url.h "${CMAKE_SOURCE_DIR}/bin/gen_test")
  add_executable(history_url_tests "${_url_runner}")
  target_link_libraries(history_url_tests PRIVATE ${TEXTMATE_DEBUG_LIBS} "-framework Foundation")
  add_test(NAME history-url COMMAND history_url_tests)

  set(_parse_runner "${CMAKE_CURRENT_BINARY_DIR}/parse_test_runner.cc")
  add_custom_command(OUTPUT "${_parse_runner}"
    COMMAND "${CMAKE_SOURCE_DIR}/bin/gen_test" "${CMAKE_CURRENT_SOURCE_DIR}/tests/t_git_parse.cc" > "${_parse_runner}"
    DEPENDS tests/t_git_parse.cc src/git_parse.h "${CMAKE_SOURCE_DIR}/bin/gen_test")
  add_executable(history_parse_tests "${_parse_runner}" src/git_parse.cc)
  target_link_libraries(history_parse_tests PRIVATE ${TEXTMATE_DEBUG_LIBS} "-framework Foundation")
  add_test(NAME history-parse COMMAND history_parse_tests)

  set(_filter_runner "${CMAKE_CURRENT_BINARY_DIR}/filter_test_runner.cc")
  add_custom_command(OUTPUT "${_filter_runner}"
    COMMAND "${CMAKE_SOURCE_DIR}/bin/gen_test" "${CMAKE_CURRENT_SOURCE_DIR}/tests/t_history_filter.cc" > "${_filter_runner}"
    DEPENDS tests/t_history_filter.cc src/history_filter.h "${CMAKE_SOURCE_DIR}/bin/gen_test")
  add_executable(history_filter_tests "${_filter_runner}" src/history_filter.cc)
  target_link_libraries(history_filter_tests PRIVATE ${TEXTMATE_DEBUG_LIBS} "-framework Foundation")
  add_test(NAME history-filter COMMAND history_filter_tests)

  find_program(HISTORY_TEST_GIT_EXECUTABLE git)
  if(HISTORY_TEST_GIT_EXECUTABLE)
    set(_repository_runner "${CMAKE_CURRENT_BINARY_DIR}/repository_test_runner.mm")
    add_custom_command(OUTPUT "${_repository_runner}"
      COMMAND "${CMAKE_SOURCE_DIR}/bin/gen_test" "${CMAKE_CURRENT_SOURCE_DIR}/tests/t_git_repository.mm" > "${_repository_runner}"
      DEPENDS tests/t_git_repository.mm src/git_repository.h "${CMAKE_SOURCE_DIR}/bin/gen_test")
    add_executable(history_repository_tests "${_repository_runner}" src/git_repository.mm src/git_parse.cc)
    target_compile_definitions(history_repository_tests PRIVATE HISTORY_TEST_GIT="${HISTORY_TEST_GIT_EXECUTABLE}")
    target_link_libraries(history_repository_tests PRIVATE io ns text ${TEXTMATE_DEBUG_LIBS} "-framework Foundation")
    add_test(NAME history-repository COMMAND history_repository_tests)

    set(_stream_runner "${CMAKE_CURRENT_BINARY_DIR}/stream_test_runner.mm")
    add_custom_command(OUTPUT "${_stream_runner}"
      COMMAND "${CMAKE_SOURCE_DIR}/bin/gen_test" "${CMAKE_CURRENT_SOURCE_DIR}/tests/t_log_stream.mm" > "${_stream_runner}"
      DEPENDS tests/t_log_stream.mm src/HistoryLogStream.h src/git_parse.h "${CMAKE_SOURCE_DIR}/bin/gen_test")
    add_executable(history_stream_tests "${_stream_runner}" src/HistoryLogStream.mm src/git_repository.mm src/git_parse.cc)
    target_compile_definitions(history_stream_tests PRIVATE HISTORY_TEST_GIT="${HISTORY_TEST_GIT_EXECUTABLE}")
    target_link_libraries(history_stream_tests PRIVATE io ns text ${TEXTMATE_DEBUG_LIBS} "-framework Foundation")
    add_test(NAME history-stream COMMAND history_stream_tests)

    # The layout, on hand-made shapes, random graphs and this repository's history.
    set(_graph_runner "${CMAKE_CURRENT_BINARY_DIR}/graph_test_runner.mm")
    add_custom_command(OUTPUT "${_graph_runner}"
      COMMAND "${CMAKE_SOURCE_DIR}/bin/gen_test" "${CMAKE_CURRENT_SOURCE_DIR}/tests/t_history_graph.mm" > "${_graph_runner}"
      DEPENDS tests/t_history_graph.mm src/history_graph.h "${CMAKE_SOURCE_DIR}/bin/gen_test")
    add_executable(history_graph_tests "${_graph_runner}" src/history_graph.cc)
    target_compile_definitions(history_graph_tests PRIVATE HISTORY_TEST_GIT="${HISTORY_TEST_GIT_EXECUTABLE}" HISTORY_SOURCE_DIR="${CMAKE_SOURCE_DIR}")
    target_link_libraries(history_graph_tests PRIVATE ${TEXTMATE_DEBUG_LIBS} "-framework Foundation")
    add_test(NAME history-graph COMMAND history_graph_tests)

    # The model over a real repository; also `history_model_tests --benchmark <git dir>`.
    add_executable(history_model_tests tests/model_tests.mm src/HistoryModel.mm src/HistoryLogStream.mm src/git_repository.mm src/git_parse.cc src/history_graph.cc src/history_filter.cc)
    target_compile_definitions(history_model_tests PRIVATE HISTORY_TEST_GIT="${HISTORY_TEST_GIT_EXECUTABLE}")
    target_link_libraries(history_model_tests PRIVATE io ns text ${TEXTMATE_DEBUG_LIBS} "-framework Foundation")
    add_test(NAME history-model COMMAND history_model_tests)

    # The window's layout, offscreen on this repository.
    add_executable(history_window_tests tests/window_tests.mm src/HistoryWindowController.mm src/HistoryModel.mm src/HistoryLogStream.mm src/git_repository.mm src/git_parse.cc src/history_graph.cc src/history_filter.cc src/HistoryGraphView.mm src/HistorySidebar.mm src/HistoryCommitView.mm src/HistoryActions.mm ${_history_diff_sources})
    target_compile_definitions(history_window_tests PRIVATE HISTORY_TEST_GIT="${HISTORY_TEST_GIT_EXECUTABLE}" HISTORY_SOURCE_DIR="${CMAKE_SOURCE_DIR}")
    target_link_libraries(history_window_tests PRIVATE io ns text ${_history_diff_libraries} ${TEXTMATE_DEBUG_LIBS} "-framework Cocoa")
    add_test(NAME history-window COMMAND history_window_tests)
  endif()

  # Runs the signed app binary (hardened runtime, real entitlements).
  add_test(NAME history-launch COMMAND $<TARGET_FILE:History> --check-launch)
  set_tests_properties(history-launch PROPERTIES PASS_REGULAR_EXPRESSION "^History launched")

  add_test(NAME tm-history-help COMMAND tm-history --help)
  set_tests_properties(tm-history-help PROPERTIES PASS_REGULAR_EXPRESSION "^Usage: tm-history")
  add_test(NAME tm-history-rejects-missing-folder COMMAND tm-history /nonexistent-tm-history-folder)
  set_tests_properties(tm-history-rejects-missing-folder PROPERTIES PASS_REGULAR_EXPRESSION "is not a folder")
endif()
