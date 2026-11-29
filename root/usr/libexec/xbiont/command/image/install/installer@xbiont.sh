#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# image-install/installer@xbiont: run the image installer with XBiont

x::log_info 'Running XBiont installer'
exec /usr/bin/xbiont run installer
