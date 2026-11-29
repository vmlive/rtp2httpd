#include "platform_compat.h"

#if defined(__ANDROID__) && __ANDROID_API__ < 24

#include <linux/rtnetlink.h>
#include <stdlib.h>
#include <unistd.h>

struct android_interface_address {
  struct ifaddrs entry;
  struct sockaddr_storage address;
  char name[IFNAMSIZ];
};

void platform_freeifaddrs(struct ifaddrs *addresses) {
  while (addresses) {
    struct ifaddrs *next = addresses->ifa_next;
    free(addresses);
    addresses = next;
  }
}

static int add_interface_address(int ioctl_fd, struct nlmsghdr *message, struct ifaddrs **addresses) {
  if (message->nlmsg_len < NLMSG_LENGTH(sizeof(struct ifaddrmsg)))
    return 0;

  struct ifaddrmsg *info = NLMSG_DATA(message);
  if (info->ifa_family != AF_INET && info->ifa_family != AF_INET6)
    return 0;

  size_t length = info->ifa_family == AF_INET ? sizeof(struct in_addr) : sizeof(struct in6_addr);
  const void *address = NULL;
  size_t attributes_length = IFA_PAYLOAD(message);
  const char *attributes = (const char *)info + NLMSG_ALIGN(sizeof(*info));
  for (size_t offset = 0; offset + sizeof(struct rtattr) <= attributes_length;) {
    const struct rtattr *attr = (const void *)(attributes + offset);
    if (!RTA_OK(attr, attributes_length - offset))
      break;
    offset += RTA_ALIGN(attr->rta_len);
    if (RTA_PAYLOAD(attr) != length)
      continue;
    if (attr->rta_type == IFA_LOCAL) {
      address = RTA_DATA(attr);
      break;
    }
    if (attr->rta_type == IFA_ADDRESS)
      address = RTA_DATA(attr);
  }
  if (!address)
    return 0;

  struct ifreq request = {.ifr_ifindex = (int)info->ifa_index};
  if (ioctl(ioctl_fd, SIOCGIFNAME, &request) < 0 || ioctl(ioctl_fd, SIOCGIFFLAGS, &request) < 0)
    return 0;

  struct android_interface_address *item = calloc(1, sizeof(*item));
  if (!item)
    return -1;

  memcpy(item->name, request.ifr_name, sizeof(item->name));
  item->name[sizeof(item->name) - 1] = '\0';
  item->entry.ifa_name = item->name;
  item->entry.ifa_flags = (unsigned short)request.ifr_flags;
  item->entry.ifa_addr = (struct sockaddr *)(void *)&item->address;

  if (info->ifa_family == AF_INET) {
    struct sockaddr_in *ipv4 = (struct sockaddr_in *)(void *)&item->address;
    ipv4->sin_family = AF_INET;
    memcpy(&ipv4->sin_addr, address, length);
  } else {
    struct sockaddr_in6 *ipv6 = (struct sockaddr_in6 *)(void *)&item->address;
    ipv6->sin6_family = AF_INET6;
    memcpy(&ipv6->sin6_addr, address, length);
    if (IN6_IS_ADDR_LINKLOCAL(&ipv6->sin6_addr))
      ipv6->sin6_scope_id = info->ifa_index;
  }

  /* Keep the kernel's enumeration order for interface selection. */
  *addresses = &item->entry;
  return 0;
}

static int read_interface_addresses(int route_fd, int ioctl_fd, struct ifaddrs **addresses) {
  struct ifaddrs **tail = addresses;
  union {
    struct nlmsghdr aligned;
    unsigned char bytes[32768];
  } buffer;

  for (;;) {
    struct sockaddr_nl sender = {0};
    socklen_t sender_length = sizeof(sender);
    ssize_t length = recvfrom(route_fd, buffer.bytes, sizeof(buffer.bytes), MSG_TRUNC,
                              (struct sockaddr *)(void *)&sender, &sender_length);
    if (length < 0 && errno == EINTR)
      continue;
    if (length < 0)
      return -1;
    if (sender.nl_pid != 0)
      continue;
    if (length == 0 || (size_t)length > sizeof(buffer.bytes)) {
      errno = EIO;
      return -1;
    }

    for (size_t offset = 0; offset + sizeof(struct nlmsghdr) <= (size_t)length;) {
      struct nlmsghdr *message = (void *)(buffer.bytes + offset);
      if (!NLMSG_OK(message, (size_t)length - offset))
        break;
      offset += NLMSG_ALIGN(message->nlmsg_len);
      if (message->nlmsg_type == NLMSG_DONE)
        return 0;
      if (message->nlmsg_type == NLMSG_ERROR) {
        errno = EIO;
        return -1;
      }
      if (message->nlmsg_type != RTM_NEWADDR)
        continue;
      if (add_interface_address(ioctl_fd, message, tail) < 0)
        return -1;
      if (*tail)
        tail = &(*tail)->ifa_next;
    }
  }
}

int platform_getifaddrs(struct ifaddrs **addresses) {
  *addresses = NULL;
  int route_fd = socket(AF_NETLINK, SOCK_RAW, NETLINK_ROUTE);
  if (route_fd < 0)
    return -1;

  int ioctl_fd = socket(AF_INET, SOCK_DGRAM, 0);
  struct sockaddr_nl kernel = {.nl_family = AF_NETLINK};
  struct {
    struct nlmsghdr header;
    struct ifaddrmsg address;
  } request = {
      .header = {.nlmsg_len = NLMSG_LENGTH(sizeof(struct ifaddrmsg)),
                 .nlmsg_type = RTM_GETADDR,
                 .nlmsg_flags = NLM_F_REQUEST | NLM_F_DUMP,
                 .nlmsg_seq = 1},
      .address = {.ifa_family = AF_UNSPEC},
  };

  int result = -1;
  if (ioctl_fd >= 0 && connect(route_fd, (const struct sockaddr *)(const void *)&kernel, sizeof(kernel)) == 0 &&
      send(route_fd, &request, request.header.nlmsg_len, 0) >= 0) {
    result = read_interface_addresses(route_fd, ioctl_fd, addresses);
  }

  int saved_errno = errno;
  if (ioctl_fd >= 0)
    close(ioctl_fd);
  close(route_fd);
  if (result < 0) {
    platform_freeifaddrs(*addresses);
    *addresses = NULL;
    errno = saved_errno;
  }
  return result;
}

#endif
