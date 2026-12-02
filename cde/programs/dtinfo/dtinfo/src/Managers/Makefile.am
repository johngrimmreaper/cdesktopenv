MAINTAINERCLEANFILES = Makefile.in

noinst_LIBRARIES = libManagers.a

# get our env
include $(top_srcdir)/programs/dtinfo/dtinfo_env.mk

# class info
include Classlist.mk

libManagers_a_CXXFLAGS = $(DTINFO_DEFINES) $(DTINFO_INCLUDES)
libManagers_a_SOURCES = ../Prelude.h $(Managers_SRCS)

RANLIB = echo

if !AIX
libManagers_a_AR = $(LD) -r -o
else
libManagers_a_AR = $(LD) -b64 -r -o
endif
BUILT_SOURCES = Managers.msg
CLEANFILES = $(BUILT_SOURCES)

Managers.msg:
	cat $(Managers_MSGS) > $@
