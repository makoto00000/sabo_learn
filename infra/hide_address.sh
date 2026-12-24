#!/usr/bin/env bash
# The log is public, so the address of the Worker is left out of it.
exec sed -E 's#[A-Za-z0-9.-]+\.workers\.dev#(address)#g'
