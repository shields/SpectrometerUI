// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-License-Identifier: BSD-3-Clause

#pragma once

#ifndef Q_MOC_RUN

#include "Core.hpp"

#include <QElapsedTimer>
#include <QSaveFile>
#include <QFileInfo>
#include <QtEndian>
#include <QThread>
#include <QFile>
#include <QDir>

#ifndef ALGORITHM_TESTS

# include <QMetaEnum>
# include <QDateTime>
# include <QVariant>

# ifdef USE_QT_SERIAL_PORT
#  include <QSerialPortInfo>
#  include <QSerialPort>
# endif

#else

# include <QtTest/QtTest>
# include <QProcess>

#endif

using namespace Qt::StringLiterals;

#endif
