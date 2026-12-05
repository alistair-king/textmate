#include <io/exec.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>

// A spawned command leads its own process group, so signalling the group also
// stops what it started (a sh -c's commands), not just the shell itself.
void test_spawn_signals_reach_grandchildren ()
{
	char pidFile[] = "/tmp/textmate-spawn-XXXXXX";
	int fd = mkstemp(pidFile);
	OAK_ASSERT(fd != -1);
	close(fd);

	std::string const script = std::string("sleep 30 & echo $! > ") + pidFile + "; wait";
	io::process_t process = io::spawn(std::vector<std::string>{ "/bin/sh", "-c", script });
	OAK_ASSERT(process);
	close(process.in);
	OAK_ASSERT_EQ(getpgid(process.pid), process.pid);

	pid_t grandchild = 0;
	for(int i = 0; i < 100 && grandchild <= 0; ++i)
	{
		usleep(20000);
		if(FILE* file = fopen(pidFile, "r"))
		{
			if(fscanf(file, "%d", &grandchild) != 1)
				grandchild = 0;
			fclose(file);
		}
	}
	OAK_ASSERT(grandchild > 0);
	OAK_ASSERT_EQ(getpgid(grandchild), process.pid);

	OAK_ASSERT_EQ(kill(-process.pid, SIGKILL), 0);
	int status;
	OAK_ASSERT_EQ(waitpid(process.pid, &status, 0), process.pid);
	usleep(50000);
	OAK_ASSERT(kill(grandchild, 0) == -1); // gone too (the shell's child, reaped by launchd)
	close(process.out);
	close(process.err);
	unlink(pidFile);
}
