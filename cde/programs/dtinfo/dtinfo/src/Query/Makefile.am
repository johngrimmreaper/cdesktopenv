MAINTAINERCLEANFILES = Makefile.in

noinst_LIBRARIES = libQuery.a

# get our env
include $(top_srcdir)/programs/dtinfo/dtinfo_env.mk

# class info
include Classlist.mk

libQuery_a_CXXFLAGS = $(DTINFO_DEFINES) $(DTINFO_INCLUDES)
libQuery_a_SOURCES = ../Prelude.h $(Query_SRCS)

RANLIB = echo

if !AIX
libQuery_a_AR = $(LD) -r -o
else
libQuery_a_AR = $(LD) -b64 -r -o
endif
BUILT_SOURCES = Query.msg
CLEANFILES = $(BUILT_SOURCES)

Query.msg:
	cat $(Query_MSGS) > $@
