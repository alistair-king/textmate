#ifndef MATE_PEER_H_T7N2XC4R
#define MATE_PEER_H_T7N2XC4R

#include <unistd.h>

// Whether the other end of a connected Unix socket runs as `uid`. mate's socket
// is in /tmp, where another user could have created it first.
inline bool peer_is_user (int fd, uid_t uid)
{
	uid_t peerUID;
	gid_t peerGID;
	return getpeereid(fd, &peerUID, &peerGID) == 0 && peerUID == uid;
}

#endif /* end of include guard: MATE_PEER_H_T7N2XC4R */
