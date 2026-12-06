#ifndef ETH_H
#define ETH_H

#include <stdbool.h>
#include <stdint.h>

#define ETH_TYPE_IP4 0x0800
#define ETH_TYPE_ARP 0x0806

uint32_t crc32(uint8_t *bytes, int size);

typedef uint8_t mac_addr_t[6];
typedef uint8_t ip_addr_t[4];

typedef struct {
  mac_addr_t dst_addr;
  mac_addr_t src_addr;
  uint16_t eth_type;
} mac_header_t;

typedef struct {
  // 1 for ethernet
  uint16_t hardware_type;

  // 0x0800 for IPv4
  uint16_t protocol_type;

  // 6 for ethernet
  uint8_t hardware_length;

  // 4 for ethernet
  uint8_t protocol_length;

  // request=1, reply=2
  uint16_t operation;

  // sender hardware address (MAC)
  mac_addr_t src_hardware_addr;

  // sender protocol address (IPv4...)
  ip_addr_t src_proto_addr;

  // destination hardware address (MAC)
  mac_addr_t dst_hardware_addr;

  // destination protocol address (IPv4...)
  ip_addr_t dst_proto_addr;

  // Zero padding to ensure MAC frame is at least 64 bytes (so arp packet is 42 bytes long)
  uint8_t zero_padding[14];
} arp_packet_t;

// Send an ethernet frame (add the preamble and CRC)
void eth_send_packet(uint8_t *bytes, int size);

// Return `-1` if the byte is the last one of the packet, and return `0` otherwise
int eth_read_byte(uint8_t *dst);

// Return `-1` if the packet is bigger than the buffer, return `0` otherwise
int eth_fill_buffer(char* buf, int size);

// Return `-1` if it fail to read the full header
int eth_parse_mac_header(const char* buf, int capa, mac_header_t* header, int *err);

// Return `-1` if it fail to read the full packet
int eth_parse_arp_packet(const char* buf, int capa, arp_packet_t* packet, int *err);

// Return `-1` if it fail to send the full header
int eth_serialize_mac_header(char* buf, int capa, mac_header_t* header, int* err);

// Return `-1` if it fail to send the full packet
int eth_serialize_arp_packet(char* buf, int capa, arp_packet_t* header, int* err);

// Drop the current packet (wait for `eth_read_byte(NULL)` to return `-1`)
void eth_drop_packet();

// Return the number of read bytes, or `-1` in case of an overflow (and drop the packet if so)
int eth_read_payload(char* payload, unsigned size);

#define ETH_NETWORK_ORDER(x) (eth_network_order((char*)(&(x)), sizeof(x)/sizeof(char)))
void eth_network_order(char* ptr, unsigned size);

#endif
