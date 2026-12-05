# rave: require authorization io plist text, frameworks ApplicationServices Security
add_executable(mate)
file(GLOB _src src/*.mm)
target_sources(mate PRIVATE ${_src})
target_link_libraries(mate PRIVATE authorization io plist text ${TEXTMATE_DEBUG_LIBS}
  "-framework ApplicationServices" "-framework Security")
target_compile_definitions(mate PRIVATE "TEXTMATE_VERSION_STRING=\"${TEXTMATE_VERSION}\"")

if(BUILD_TESTING)
  # mate talks only to TextMate run by this user (the socket is in /tmp).
  add_executable(mate-peer tests/peer.cc)
  add_test(NAME mate-peer COMMAND mate-peer)
endif()
