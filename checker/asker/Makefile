# SPDX-License-Identifier: GPL-2.0-only
obj-m := asker.o
HEADERS ?= /lib/modules/$(shell uname -r)/build
all:
	$(MAKE) -C $(HEADERS) M=$(CURDIR) modules
clean:
	$(MAKE) -C $(HEADERS) M=$(CURDIR) clean
