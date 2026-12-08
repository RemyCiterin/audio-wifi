#include <stdlib.h>
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#include <eth.h>

ip_addr_t ip_addr = {0x80, 0x12, 0xa8, 0xc0};
mac_addr_t mac_addr = {0x03, 0x02, 0x01, 0x00, 0x40, 0x00};

char mac_buffer[1024];
mac_header_t mac_header;
arp_packet_t arp_packet;

void send_arp_reply() {
  mac_header_t header = {
    .eth_type = ETH_TYPE_ARP
  };

  memcpy(header.src_addr, mac_addr, sizeof(mac_addr_t));
  memcpy(header.dst_addr, mac_header.src_addr, sizeof(mac_addr_t));

  arp_packet_t response = {
    .hardware_type = 1,                                 // Ethernet
    .protocol_type = ETH_TYPE_IP4,                      // IPv4 protocol
    .hardware_length = sizeof(mac_addr_t)/sizeof(char), // 6 bytes of MAC address
    .protocol_length = sizeof(ip_addr_t)/sizeof(char),  // 4 bytes of IPv4 address
    .operation=2,                                       // 1=REQUEST, 2=REPLY
  };

  memcpy(response.src_hardware_addr, mac_addr, sizeof(mac_addr_t));
  memcpy(response.src_proto_addr, ip_addr, sizeof(ip_addr_t));
  memcpy(response.dst_hardware_addr, arp_packet.src_hardware_addr, sizeof(mac_addr_t));
  memcpy(response.dst_proto_addr, arp_packet.src_proto_addr, sizeof(ip_addr_t));

  int err = 0;
  int offset = 0;
  int size = sizeof(mac_buffer)/sizeof(char);
  offset += eth_serialize_mac_header(mac_buffer, size, &header, &err);
  offset += eth_serialize_arp_packet(&mac_buffer[offset], size-offset, &response, &err);
  if (err) return;

  eth_send_packet(mac_buffer, offset);
}

void main_network() {
  while (1) {
    int size = eth_fill_buffer(mac_buffer, sizeof(mac_buffer) / sizeof(char));
    if (size == -1) { eth_drop_packet(); continue; }

    int err=0;
    int offset = 0;
    offset += eth_parse_mac_header(mac_buffer, size, &mac_header, &err);
    if (size - offset < 4) continue;
    if (err) continue;

    for (int i=0; i < size; i++) {
      printf("%x ", mac_buffer[i]);
      if ((i+1) % 16 == 0 || i+1 == size) printf("\n");
    }

    uint32_t expected_crc = *(uint32_t*)(&mac_buffer[size-4]);
    uint32_t actual_crc = crc32(mac_buffer, size-4);

    if (expected_crc != actual_crc) {
      printf("CRC: mismatch %x != %x", expected_crc, actual_crc);
      continue;
    }

    for (int i=0; i < 6; i++) printf("%x.", mac_header.dst_addr[6-1-i]); printf("\n");
    for (int i=0; i < 6; i++) printf("%x.", mac_header.src_addr[6-1-i]); printf("\n");

    switch (mac_header.eth_type) {
      case ETH_TYPE_IP4:
        printf("IP4 request\n");
        for (int i=0; i < size; i++) printf("%c", mac_buffer[i]);
        break;
      case ETH_TYPE_ARP:
        printf("ARP request\n");
        eth_parse_arp_packet(&mac_buffer[offset], sizeof(mac_buffer)-offset, &arp_packet, &err);
        if (err) continue;
        printf("send arp reply\n");
        send_arp_reply();
        break;
      default:
        printf("UNKNOWN eth type: %x\n", (int)mac_header.eth_type);
        break;
    }

    printf("Hello world!\n");
    // Now process packet
  }
}
