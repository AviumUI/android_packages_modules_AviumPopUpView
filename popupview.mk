# Copyright (C) 2026 The AviumUI Project
# SPDX-License-Identifier: Apache-2.0
#
# Include this makefile in product configuration (e.g., vendor/avium/config/common.mk):
#   $(call inherit-product-if-exists, packages/modules/AviumPopUpView/popupview.mk)

PRODUCT_PACKAGES += \
    com.avium.popupview

PRODUCT_APEX_SYSTEM_SERVER_JARS += \
    com.avium.popupview:service-avium-popupview

PRODUCT_SYSTEM_PROPERTIES += \
    ro.avium.feature.pop_up_view=true
