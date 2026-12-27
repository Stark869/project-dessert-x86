#!/usr/bin/env python3
"""options.py -- put kernel/options.txt into a kernel configuration, and check what became of it.

  options.py set OLD.config NEW.config     NEW = OLD with the options of the list (run "make olddefconfig" on it afterwards)
  options.py check .config                 after olddefconfig: lists what did not come out as asked; status 1 if one of them has a "!"
"""
import pathlib
import re
import sys

LIST = pathlib.Path(__file__).resolve().with_name('options.txt')


def read_list(path=LIST):
    """-> ({name: value}, {names that must come out as asked})"""
    options, needed = {}, set()

    def add(name, value, where):
        if options.setdefault(name, value) != value:
            sys.exit(f'{path.name}:{where}: {name} was {options[name]} before')

    for number, line in enumerate(path.read_text().splitlines(), 1):
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        if m := re.fullmatch(r'([ymn]):((?: +!?\w+)+)', line):
            for name in m[2].split():
                add(name.lstrip('!'), m[1], number)
                if name[0] == '!':
                    needed.add(name[1:])
        elif m := re.fullmatch(r'(!?)(\w+) = (\d+|".*")', line):
            add(m[2], m[3], number)
            if m[1]:
                needed.add(m[2])
        else:
            sys.exit(f'{path.name}:{number}: not understood: {line}')
    return options, needed


def read_config(path):
    config = {}
    for line in pathlib.Path(path).read_text().splitlines():
        if m := re.fullmatch(r'CONFIG_(\w+)=(.*)|# CONFIG_(\w+) is not set', line):
            config[m[1] or m[3]] = m[2] if m[1] else 'n'
    return config


def main():
    options, needed = read_list()
    if len(sys.argv) == 4 and sys.argv[1] == 'set':
        config = read_config(sys.argv[2]) | options
        pathlib.Path(sys.argv[3]).write_text(''.join(
            f'# CONFIG_{name} is not set\n' if value == 'n' else f'CONFIG_{name}={value}\n' for name, value in config.items()))
    elif len(sys.argv) == 3 and sys.argv[1] == 'check':
        config = read_config(sys.argv[2])
        other = {name: config.get(name, 'n') for name, value in options.items() if config.get(name, 'n') != value}
        for name, value in sorted(other.items(), key=lambda o: (o[0] not in needed, o[0])):
            print(f'{"ERROR" if name in needed else "note "} CONFIG_{name} is {value}, asked for {options[name]}')
        sys.exit(1 if needed & other.keys() else 0)
    else:
        sys.exit(__doc__)


if __name__ == '__main__':
    main()
