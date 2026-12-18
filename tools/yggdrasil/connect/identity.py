#!/usr/bin/env python3
import sys

sys.dont_write_bytecode = True
from _launch import cli

if __name__ == "__main__":
    cli("identity")
