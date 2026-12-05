#include "../src/peer.h"
#include <cstdio>
#include <sys/socket.h>

static int failures = 0;
#define CHECK(expr) do { if(!(expr)) { fprintf(stderr, "%s:%d: Assertion failed: %s\n", __FILE__, __LINE__, #expr); ++failures; } } while(false)

// mate sends nothing until the socket's other end is TextMate run by this user.
int main ()
{
	int sockets[2];
	CHECK(socketpair(AF_UNIX, SOCK_STREAM, 0, sockets) == 0);
	CHECK(peer_is_user(sockets[0], getuid()));      // the peer is this process
	CHECK(!peer_is_user(sockets[0], getuid() + 1)); // as another user it is refused
	close(sockets[1]);
	close(sockets[0]);
	CHECK(!peer_is_user(sockets[0], getuid()));     // a closed socket has no peer

	int pipes[2];
	CHECK(pipe(pipes) == 0);
	CHECK(!peer_is_user(pipes[0], getuid()));       // not a socket
	close(pipes[0]);
	close(pipes[1]);

	if(!failures)
		puts("mate peer check passed.");
	return failures ? 1 : 0;
}
