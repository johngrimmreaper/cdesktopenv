MAINTAINERCLEANFILES = Makefile.in

noinst_LIBRARIES = libDtSR.a

# get our env
include $(top_srcdir)/programs/dtinfo/dtinfo_env.mk

# class info
include Classlist.mk

libDtSR_a_CXXFLAGS = -I../Base -I./Util_Classes -I../..	\
	$(DTINFO_DEFINES) $(DTINFO_INCLUDES)
libDtSR_a_SOURCES = $(DtSR_SRCS)

RANLIB = echo

if !AIX
libDtSR_a_AR = $(LD) -r -o
else
libDtSR_a_AR = $(LD) -b64 -r -o
endif
BUILT_SOURCES = DtSR.msg
CLEANFILES = $(BUILT_SOURCES)

DtSR.msg:
	cat $(DtSR_MSGS) > $@
