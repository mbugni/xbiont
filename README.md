# Xbiont - The Linux Symbiont

This project is a framework to build Linux systems for personal computing.
You can build and try the live image using virtualization software such as
[Virt-Manager](https://virt-manager.org), then install it on your PC if you want.
You can also customize the image starting from generated recipes.

## The biological metaphor

The name "symbiont" is inspired by the biological concept of a symbiotic relationship, where two different organisms live together in close association, often benefiting each other. Xbiont represents a digital organism in such a relationship with the Linux system, providing services and utilities to it.

Living systems are fascinating not because they are perfect, but because they endure. They preserve a stable identity while adapting to change, recover from injury, and produce complex behavior through simple local interactions.

Xbiont [takes inspiration from this model](./docs/how-it-works.md). Its DNA variables describe immutable facts, while small scripts react to system events like reflexes, allowing the system to adapt without relying on central control. Homeostasis inspires its self-correcting behavior; evolution inspires small, verified changes rather than uncontrolled growth.

The user is part of this ecosystem. Xbiont exists in a mutually beneficial relationship with the machine and the person using it: the system offers robustness, coherence, and reduced complexity, while the user provides purpose, context, and direction. Maintenance must therefore protect both the symbiont's integrity and the user's data, choices, and customizations.

It assists during the entire [life cycle of the system](./docs/lifecycle.md), from building to installation and maintenance.

Main goals of the symbiont are to:
* build and install the system through an image;
* preserve homeostasis without stagnation;
* facilitate interaction with humans;
* expand the system usage (extra repositories and support for external devices);
* survive and evolve through controlled adaptation.

## Supported distributions

The following table illustrates the supported distributions and their intended target:

| Distribution | Architecture | Target hardware era | Desktop         |
| ------------ | ------------ | ------------------- | --------------- |
| Debian 11    | i686, x86_64 | 2001-2010           | Trinity R14.1.x |
| Debian 12-13 | x86_64       | 2011-2025           | KDE Plasma 5/6  |
| CentOS 10    | x86-64-v3    | 2025-now            | KDE Plasma 6.x  |
| Fedora 43-45 | x86_64       | 2025-now            | KDE Plasma 6.x  |

Each distribution is a distinct climate zone within this ecosystem. Fedora exposes Xbiont to rapid change, Debian 12/13 and CentOS 10 preserve proven stability, and Debian 11 preserves a legacy habitat for older hardware.

## Basic components

The fundamental building blocks of the symbiont are:

* KDE-based desktop - primary graphical platform (Trinity only for legacy hardware)
* Flatpak - primary integrated application distribution mechanism for modern graphical systems
* systemd - for managing system interactions
* Bash - for running the system scripts
* Kiwi NG - for building the system image
* Podman - for building in an isolated environment

## Licensing (SPDX-License-Identifier: GPL-3.0-or-later)
This is free software: you can redistribute it and/or modify it under the terms of
the GNU General Public License as published by the Free Software Foundation, under
version 3 of the License, or (at your option) any later version.

This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with this program.
If not, see <http://www.gnu.org/licenses/>.

## Changelog
All notable changes to this project will be documented in the [`CHANGELOG.md`](CHANGELOG.md) file.
