#include <authorization/connection.h>

#define SOCKET_PATH "/tmp/auth_server.sock"

void test_connection ()
{
	int sockets[2];
	socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets[0]);

	pid_t pid = fork();
	if(pid == 0) // child
	{
		connection_t conn(sockets[0]);

		std::string greeting;
		int version;
		conn >> greeting >> version;
		OAK_ASSERT_EQ(greeting, "welcome!");
		OAK_ASSERT_EQ(version, 42);
		conn << "I am bored" << "quit";
		_exit(0);
	}
	else if(pid != -1) // parent
	{
		connection_t conn(sockets[1]);
		conn << "welcome!" << 42;

		std::string msg, cmd;
		conn >> msg >> cmd;

		OAK_ASSERT_EQ(msg, "I am bored");
		OAK_ASSERT_EQ(cmd, "quit");

		int status;
		waitpid(pid, &status, 0);
	}
}

// The privileged helper reads requests before authorizing them: a length the
// peer cannot have, or a peer leaving mid-string, ends the connection instead
// of throwing (bad_alloc) or spinning on end-of-file.
void test_untrusted_lengths_end_the_connection ()
{
	int sockets[2];
	OAK_ASSERT(socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets[0]) == 0);
	{
		connection_t writer(sockets[1]);
		writer << size_t(4611686018427387904ULL); // a string length of 2^62 bytes
	}
	connection_t reader(sockets[0]);
	std::string command = "unchanged", next = "unchanged";
	reader >> command >> next;
	OAK_ASSERT(command.empty() && next.empty());
}

void test_peer_leaving_mid_string_ends_the_connection ()
{
	int sockets[2];
	OAK_ASSERT(socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets[0]) == 0);
	{
		connection_t writer(sockets[1]);
		writer << size_t(100);
		write(sockets[1], "abc", 3); // then gone
	}
	connection_t reader(sockets[0]);
	std::string command, next = "unchanged";
	reader >> command >> next;
	OAK_ASSERT_EQ(command, "abc");
	OAK_ASSERT(next.empty());
}
