#ifndef MT_X86_64_SUPPORT_H
#define MT_X86_64_SUPPORT_H

#include <stdint.h>

static inline uint8_t mt_x86_inb(uint16_t port) {
  uint8_t value;
  __asm__ volatile("inb %1, %0" : "=a"(value) : "Nd"(port));
  return value;
}

static inline void mt_x86_outb(uint16_t port, uint8_t value) {
  __asm__ volatile("outb %0, %1" : : "a"(value), "Nd"(port));
}

static inline uint16_t mt_x86_inw(uint16_t port) {
  uint16_t value;
  __asm__ volatile("inw %1, %0" : "=a"(value) : "Nd"(port));
  return value;
}

static inline void mt_x86_outw(uint16_t port, uint16_t value) {
  __asm__ volatile("outw %0, %1" : : "a"(value), "Nd"(port));
}

static inline uint32_t mt_x86_inl(uint16_t port) {
  uint32_t value;
  __asm__ volatile("inl %1, %0" : "=a"(value) : "Nd"(port));
  return value;
}

static inline void mt_x86_outl(uint16_t port, uint32_t value) {
  __asm__ volatile("outl %0, %1" : : "a"(value), "Nd"(port));
}

static inline void mt_x86_cli(void) {
  __asm__ volatile("cli" ::: "memory");
}

static inline void mt_x86_sti(void) {
  __asm__ volatile("sti" ::: "memory");
}

static inline void mt_x86_hlt(void) {
  __asm__ volatile("hlt" ::: "memory");
}

static inline void mt_x86_pause(void) {
  __asm__ volatile("pause" ::: "memory");
}

static inline uintptr_t mt_x86_read_cr3(void) {
  uintptr_t value;
  __asm__ volatile("mov %%cr3, %0" : "=r"(value));
  return value;
}

static inline void mt_x86_write_cr3(uintptr_t value) {
  __asm__ volatile("mov %0, %%cr3" : : "r"(value) : "memory");
}

static inline void mt_x86_lidt(const void *base, uint16_t limit) {
  struct __attribute__((packed)) {
    uint16_t limit;
    uint64_t base;
  } idtr = { limit, (uint64_t)(uintptr_t)base };
  __asm__ volatile("lidt %0" : : "m"(idtr) : "memory");
}

static inline void mt_x86_lgdt(const void *base, uint16_t limit) {
  struct __attribute__((packed)) {
    uint16_t limit;
    uint64_t base;
  } gdtr = { limit, (uint64_t)(uintptr_t)base };
  __asm__ volatile("lgdt %0" : : "m"(gdtr) : "memory");
}

struct mt_x86_idt_entry {
  uint16_t off_low;
  uint16_t selector;
  uint8_t ist;
  uint8_t type_attr;
  uint16_t off_mid;
  uint32_t off_high;
  uint32_t zero;
} __attribute__((packed));

static struct mt_x86_idt_entry mt_x86_idt[256] __attribute__((unused));

static inline void mt_x86_install_idt(void (*handler)(void *), int32_t vector) {
  if (vector < 0 || vector > 255) {
    return;
  }
  uint64_t addr = (uint64_t)(uintptr_t)handler;
  struct mt_x86_idt_entry *entry = &mt_x86_idt[vector];
  entry->off_low = (uint16_t)(addr & 0xFFFFu);
  entry->selector = 0x08;
  entry->ist = 0;
  entry->type_attr = 0x8Eu;
  entry->off_mid = (uint16_t)((addr >> 16) & 0xFFFFu);
  entry->off_high = (uint32_t)((addr >> 32) & 0xFFFFFFFFu);
  entry->zero = 0;
  struct __attribute__((packed)) {
    uint16_t limit;
    uint64_t base;
  } idtr = { (uint16_t)(sizeof(mt_x86_idt) - 1), (uint64_t)(uintptr_t)&mt_x86_idt[0] };
  __asm__ volatile("lidt %0" : : "m"(idtr) : "memory");
}

static inline void mt_x86_ltr(uint16_t selector) {
  __asm__ volatile("ltr %0" : : "r"(selector));
}

static inline uint64_t mt_x86_rdmsr(uint32_t msr) {
  uint32_t low;
  uint32_t high;
  __asm__ volatile("rdmsr" : "=a"(low), "=d"(high) : "c"(msr));
  return ((uint64_t)high << 32) | low;
}

static inline void mt_x86_wrmsr(uint32_t msr, uint64_t value) {
  __asm__ volatile("wrmsr" : : "c"(msr), "a"((uint32_t)value), "d"((uint32_t)(value >> 32)) : "memory");
}

static inline uint64_t mt_x86_rdtsc(void) {
  uint32_t low;
  uint32_t high;
  __asm__ volatile("rdtsc" : "=a"(low), "=d"(high));
  return ((uint64_t)high << 32) | low;
}

static inline void mt_x86_io_wait(void) {
  __asm__ volatile("outb %%al, $0x80" : : "a"((uint8_t)0));
}

#endif
