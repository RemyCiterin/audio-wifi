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

typedef struct {
  // Version (bits 0-3) and IHL (bits 4-7)
  // Version is always equal to 4
  // Only 5 is supported for IHL here (5-word headers <==> no options)
  uint8_t version_and_ihl;

  // DSCP (bits 0-5) and ECN (bits 6-7)
  uint8_t dscp_and_ecn;

  // Total length of the header+payload in bytes
  uint16_t total_length;

  // ID for tracking
  uint16_t identification;

  // FLAGS (bit 0 is reserved, bit 1 is Don't Fragment, bit 2 is More Fragments, all except the last
  // fragment have this flag set), then the fragment offset is in unit of 8 bytes
  uint16_t flags_and_fragment_offset;

  // Time to live in seconds
  uint8_t time_to_live;

  // 6 is TCP and 17 is UDP
  uint8_t protocol;

  // 1-complement sum of all the fields in the header
  uint16_t header_checksum;

  // IP source address
  ip_addr_t src_addr;

  // IP destination address
  ip_addr_t dst_addr;
} ip_header_t;

typedef struct {
  // TCP source port
  uint16_t src_port;

  // TCP destination port
  uint16_t dst_port;


  uint32_t sequence_number;

  uint32_t ack_number;

  // Size of the TCP header in 32-bits words
  uint8_t data_offset;

  // CWR: Congestion window reduced
  // ECE: Echo
  // URG: Indicates that the Urgent pointer field is significant
  // ACK: Indicates that the Acknowledgment field is significant
  // PSH
  // RST
  // SYN
  // FIN
  uint8_t flags;

  // Size of the receive window
  uint16_t window;

  uint16_t checksum;

  uint16_t urgent_pointer;
} tcp_header_t;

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
