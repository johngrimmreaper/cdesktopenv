MAINTAINERCLEANFILES = Makefile.in

noinst_LIBRARIES = libPreferences.a

# get our env
include $(top_srcdir)/programs/dtinfo/dtinfo_env.mk

# class info
include Classlist.mk

libPreferences_a_CXXFLAGS = $(DTINFO_DEFINES) $(DTINFO_INCLUDES)

libPreferences_a_SOURCES = ../Prelude.h $(Preferences_SRCS)

RANLIB = echo

if !AIX
libPreferences_a_AR = $(LD) -r -o
else
libPreferences_a_AR = $(LD) -b64 -r -o
endif
