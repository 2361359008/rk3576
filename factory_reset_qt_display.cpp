#include <QApplication>
#include <QDateTime>
#include <QDialog>
#include <QFile>
#include <QFont>
#include <QHBoxLayout>
#include <QLabel>
#include <QShortcut>
#include <QPushButton>
#include <QProgressBar>
#include <QScreen>
#include <QStringList>
#include <QTextStream>
#include <QVBoxLayout>
#include <QWidget>
#include <QTimer>

int main(int argc, char *argv[]) {
    QApplication app(argc, argv);

    QString title = argc > 1 ? QString::fromLocal8Bit(argv[1]) : QStringLiteral("FACTORY RESET");
    QString message = argc > 2 ? QString::fromLocal8Bit(argv[2]) : QStringLiteral("Preparing recovery environment");
    int progress = argc > 3 ? QString::fromLocal8Bit(argv[3]).toInt() : 0;
    int seconds = argc > 4 ? QString::fromLocal8Bit(argv[4]).toInt() : 0;
    QString statusPath = argc > 5 ? QString::fromLocal8Bit(argv[5]) : QStringLiteral("/run/factory_reset_ui.status");
    QString requestPath = QString::fromLocal8Bit(qgetenv("FACTORY_RESET_UI_REQUEST"));
    QString choicePath = QString::fromLocal8Bit(qgetenv("FACTORY_RESET_UI_CHOICE"));
    int selectTimeout = QString::fromLocal8Bit(qgetenv("FACTORY_RESET_UI_TIMEOUT")).toInt();
    if (requestPath.isEmpty()) {
        requestPath = QStringLiteral("/run/factory_reset_ui.request");
    }
    if (choicePath.isEmpty()) {
        choicePath = QStringLiteral("/run/factory_reset_ui.choice");
    }
    if (selectTimeout <= 0) {
        selectTimeout = 60;
    }
    qint64 selectStartedMs = 0;
    bool selectMode = false;
    bool choiceSubmitted = false;
    bool timeoutCanceling = false;
    bool choiceDialogOpen = false;
    QString uiLang = QStringLiteral("en");

    QWidget window;
    window.setWindowTitle(title);
    window.setStyleSheet("QWidget { background: #07111f; color: white; } QLabel#title { color: #ffffff; } QLabel#message { color: #8ee6ff; } QLabel#warn { color: #ffcc66; } QPushButton { background: #0f172a; color: white; border: 3px solid #38bdf8; border-radius: 18px; padding: 24px 28px; font-size: 30px; font-weight: 700; outline: none; } QPushButton:focus, QPushButton:hover { background: #1d4ed8; border-color: #facc15; outline: none; } QProgressBar { border: 2px solid #3b82f6; border-radius: 8px; text-align: center; color: white; height: 34px; background: #0f172a; } QProgressBar::chunk { background: #22c55e; border-radius: 6px; }");

    auto *layout = new QVBoxLayout(&window);
    layout->setContentsMargins(90, 80, 90, 80);
    layout->setSpacing(36);

    auto *titleLabel = new QLabel(title);
    titleLabel->setObjectName("title");
    titleLabel->setAlignment(Qt::AlignCenter);
    QFont titleFont;
    titleFont.setPointSize(46);
    titleFont.setBold(true);
    titleLabel->setFont(titleFont);

    auto *messageLabel = new QLabel(message);
    messageLabel->setObjectName("message");
    messageLabel->setAlignment(Qt::AlignCenter);
    messageLabel->setWordWrap(true);
    QFont messageFont;
    messageFont.setPointSize(28);
    messageLabel->setFont(messageFont);

    auto *progressBar = new QProgressBar;
    progressBar->setRange(0, 100);
    progressBar->setValue(progress < 0 ? 0 : (progress > 100 ? 100 : progress));
    progressBar->setFormat(QStringLiteral("%p%"));

    auto *buttonLayout = new QHBoxLayout;
    buttonLayout->setSpacing(24);
    auto *rootfsButton = new QPushButton(QStringLiteral("恢复系统"));
    auto *userdataButton = new QPushButton(QStringLiteral("恢复用户数据"));
    auto *allButton = new QPushButton(QStringLiteral("恢复所有"));
    rootfsButton->setFocusPolicy(Qt::StrongFocus);
    userdataButton->setFocusPolicy(Qt::StrongFocus);
    allButton->setFocusPolicy(Qt::StrongFocus);
    buttonLayout->addWidget(rootfsButton);
    buttonLayout->addWidget(userdataButton);
    buttonLayout->addWidget(allButton);

    auto *warnLabel = new QLabel(QStringLiteral("DO NOT POWER OFF"));
    warnLabel->setObjectName("warn");
    warnLabel->setAlignment(Qt::AlignCenter);
    QFont warnFont;
    warnFont.setPointSize(34);
    warnFont.setBold(true);
    warnLabel->setFont(warnFont);

    layout->addStretch(1);
    layout->addWidget(titleLabel);
    layout->addWidget(messageLabel);
    layout->addLayout(buttonLayout);
    layout->addWidget(progressBar);
    layout->addWidget(warnLabel);
    layout->addStretch(1);

    auto setSelectionVisible = [&](bool visible) {
        rootfsButton->setVisible(visible);
        userdataButton->setVisible(visible);
        allButton->setVisible(visible);
        progressBar->setVisible(!visible);
        if (visible) {
            rootfsButton->setFocus();
        } else {
            window.setFocus();
        }
    };
    setSelectionVisible(false);

    auto updateButtonText = [&]() {
        const bool zh = uiLang.toLower().startsWith(QStringLiteral("zh"));
        rootfsButton->setText(zh ? QStringLiteral("恢复系统") : QStringLiteral("Restore system"));
        userdataButton->setText(zh ? QStringLiteral("恢复用户数据") : QStringLiteral("Restore user data"));
        allButton->setText(zh ? QStringLiteral("恢复所有") : QStringLiteral("Restore all"));
    };

    auto writeChoice = [&](const QString &choice) {
        QFile file(choicePath);
        if (!file.open(QIODevice::WriteOnly | QIODevice::Text | QIODevice::Truncate)) {
            return;
        }
        QTextStream out(&file);
        out << choice << '\n';
        file.close();
        QFile::remove(requestPath);
        selectMode = false;
        choiceSubmitted = true;
        setSelectionVisible(false);
        const bool zh = uiLang.toLower().startsWith(QStringLiteral("zh"));
        messageLabel->setText(zh ? QStringLiteral("正在准备恢复出厂...") : QStringLiteral("Preparing factory reset..."));
        progressBar->setValue(0);
    };

    auto confirmResetChoice = [&](const QString &choice) {
        const bool zh = uiLang.toLower().startsWith(QStringLiteral("zh"));
        QString prompt;
        if (choice == QStringLiteral("rootfs")) {
            prompt = zh
                ? QStringLiteral("警告：确认恢复系统分区？\n用户数据不会被清空。")
                : QStringLiteral("Warning: Restore the system partition?\nUser data will not be erased.");
        } else if (choice == QStringLiteral("userdata")) {
            prompt = zh
                ? QStringLiteral("确认恢复用户数据？\n将清除用户以及 OpenClaw 数据并恢复出厂状态。是否继续？")
                : QStringLiteral("Restore user data?\nUser data and OpenClaw data will be erased, and the device will be restored to factory state. Continue?");
        } else {
            prompt = zh
                ? QStringLiteral("警告：确认恢复所有？\n将清除用户以及 OpenClaw 数据并恢复出厂状态。是否继续？")
                : QStringLiteral("Warning: Restore all?\nUser data and OpenClaw data will be erased, and the device will be restored to factory state. Continue?");
        }

        QDialog dialog(&window);
        dialog.setWindowFlags(Qt::Dialog | Qt::FramelessWindowHint);
        dialog.setModal(true);
        dialog.setStyleSheet(
            "QDialog { background: #07111f; color: white; border: 3px solid #38bdf8; border-radius: 22px; }"
            "QLabel#confirmPrompt { color: #ff3333; font-size: 34px; font-weight: 900; line-height: 150%; }"
            "QPushButton { background: #0f172a; color: white; border: 3px solid #38bdf8; border-radius: 14px; padding: 18px 32px; font-size: 28px; font-weight: 800; min-width: 190px; }"
            "QPushButton:focus, QPushButton:hover { background: #1d4ed8; border-color: #facc15; }"
        );

        auto *dialogLayout = new QVBoxLayout(&dialog);
        dialogLayout->setContentsMargins(56, 44, 56, 44);
        dialogLayout->setSpacing(34);

        auto *promptLabel = new QLabel(prompt);
        promptLabel->setObjectName("confirmPrompt");
        promptLabel->setAlignment(Qt::AlignCenter);
        promptLabel->setWordWrap(true);
        promptLabel->setMinimumWidth(860);
        promptLabel->setMaximumWidth(1100);
        dialogLayout->addWidget(promptLabel, 0, Qt::AlignCenter);

        auto *confirmLayout = new QHBoxLayout;
        confirmLayout->setSpacing(28);
        confirmLayout->addStretch(1);
        auto *confirmButton = new QPushButton(zh ? QStringLiteral("确认继续") : QStringLiteral("Continue"));
        auto *cancelButton = new QPushButton(zh ? QStringLiteral("取消") : QStringLiteral("Cancel"));
        confirmLayout->addWidget(confirmButton);
        confirmLayout->addWidget(cancelButton);
        confirmLayout->addStretch(1);
        dialogLayout->addLayout(confirmLayout);

        QObject::connect(confirmButton, &QPushButton::clicked, &dialog, &QDialog::accept);
        QObject::connect(cancelButton, &QPushButton::clicked, &dialog, &QDialog::reject);
        cancelButton->setFocus();

        dialog.adjustSize();
        QRect parentRect = window.geometry();
        dialog.move(parentRect.center() - dialog.rect().center());

        const qint64 dialogStartedMs = QDateTime::currentMSecsSinceEpoch();
        choiceDialogOpen = true;
        const bool accepted = dialog.exec() == QDialog::Accepted;
        choiceDialogOpen = false;
        if (selectStartedMs > 0) {
            selectStartedMs += QDateTime::currentMSecsSinceEpoch() - dialogStartedMs;
        }
        return accepted;
    };

    QObject::connect(rootfsButton, &QPushButton::clicked, [&]() {
        if (confirmResetChoice(QStringLiteral("rootfs"))) {
            writeChoice(QStringLiteral("rootfs"));
        }
    });
    QObject::connect(userdataButton, &QPushButton::clicked, [&]() {
        if (confirmResetChoice(QStringLiteral("userdata"))) {
            writeChoice(QStringLiteral("userdata"));
        }
    });
    QObject::connect(allButton, &QPushButton::clicked, [&]() {
        if (confirmResetChoice(QStringLiteral("all"))) {
            writeChoice(QStringLiteral("all"));
        }
    });

    auto focusNextButton = [&]() {
        if (!selectMode || choiceSubmitted || timeoutCanceling) {
            return;
        }
        if (rootfsButton->hasFocus()) {
            userdataButton->setFocus();
        } else if (userdataButton->hasFocus()) {
            allButton->setFocus();
        } else {
            rootfsButton->setFocus();
        }
    };

    auto focusPreviousButton = [&]() {
        if (!selectMode || choiceSubmitted || timeoutCanceling) {
            return;
        }
        if (allButton->hasFocus()) {
            userdataButton->setFocus();
        } else if (userdataButton->hasFocus()) {
            rootfsButton->setFocus();
        } else {
            allButton->setFocus();
        }
    };

    auto clickFocusedButton = [&]() {
        if (!selectMode || choiceSubmitted || timeoutCanceling) {
            return;
        }
        auto *button = qobject_cast<QPushButton *>(QApplication::focusWidget());
        if (button == rootfsButton || button == userdataButton || button == allButton) {
            button->click();
        }
    };

    auto *leftShortcut = new QShortcut(QKeySequence(Qt::Key_Left), &window);
    QObject::connect(leftShortcut, &QShortcut::activated, focusPreviousButton);
    auto *rightShortcut = new QShortcut(QKeySequence(Qt::Key_Right), &window);
    QObject::connect(rightShortcut, &QShortcut::activated, focusNextButton);
    auto *tabShortcut = new QShortcut(QKeySequence(Qt::Key_Tab), &window);
    QObject::connect(tabShortcut, &QShortcut::activated, focusNextButton);
    auto *backtabShortcut = new QShortcut(QKeySequence(Qt::SHIFT | Qt::Key_Tab), &window);
    QObject::connect(backtabShortcut, &QShortcut::activated, focusPreviousButton);
    auto *returnShortcut = new QShortcut(QKeySequence(Qt::Key_Return), &window);
    QObject::connect(returnShortcut, &QShortcut::activated, clickFocusedButton);
    auto *enterShortcut = new QShortcut(QKeySequence(Qt::Key_Enter), &window);
    QObject::connect(enterShortcut, &QShortcut::activated, clickFocusedButton);
    auto *spaceShortcut = new QShortcut(QKeySequence(Qt::Key_Space), &window);
    QObject::connect(spaceShortcut, &QShortcut::activated, clickFocusedButton);

    auto *escapeShortcut = new QShortcut(QKeySequence(Qt::Key_Escape), &window);
    QObject::connect(escapeShortcut, &QShortcut::activated, [&]() {
        QFile::remove(requestPath);
        app.quit();
    });

    QRect geometry = QGuiApplication::primaryScreen() ? QGuiApplication::primaryScreen()->geometry() : QRect(0, 0, 1920, 1080);
    window.setGeometry(geometry);
    window.showFullScreen();
    window.raise();
    window.activateWindow();

    auto updateFromStatus = [&]() {
        QFile file(statusPath);
        if (!file.open(QIODevice::ReadOnly | QIODevice::Text)) {
            return;
        }
        QTextStream in(&file);
        QStringList lines;
        while (!in.atEnd() && lines.size() < 4) {
            lines << in.readLine();
        }
        if (lines.size() > 0 && !lines[0].isEmpty()) {
            titleLabel->setText(lines[0]);
            window.setWindowTitle(lines[0]);
        }
        if (lines.size() > 1) {
            if (!selectMode || choiceSubmitted || timeoutCanceling) {
                messageLabel->setText(lines[1]);
            }
        }
        if (lines.size() > 2) {
            bool ok = false;
            int value = lines[2].toInt(&ok);
            if (ok) {
                progressBar->setValue(value < 0 ? 0 : (value > 100 ? 100 : value));
            }
        }
        if (lines.size() > 3) {
            uiLang = lines[3].trimmed();
            const bool zh = uiLang.toLower().startsWith(QStringLiteral("zh"));
            warnLabel->setText(zh ? QStringLiteral("请勿断电") : QStringLiteral("DO NOT POWER OFF"));
            updateButtonText();
        }
    };

    auto updateSelectionCountdown = [&]() {
        if (!selectMode || selectStartedMs <= 0 || choiceDialogOpen) {
            return;
        }
        const qint64 elapsed = (QDateTime::currentMSecsSinceEpoch() - selectStartedMs) / 1000;
        const int left = selectTimeout - static_cast<int>(elapsed);
        const bool zh = uiLang.toLower().startsWith(QStringLiteral("zh"));
        if (left > 0) {
            messageLabel->setText(zh
                ? QStringLiteral("请选择恢复方式，%1 秒后取消").arg(left)
                : QStringLiteral("Select reset mode. Cancel after %1s.").arg(left));
        } else if (!timeoutCanceling) {
            timeoutCanceling = true;
            QFile::remove(requestPath);
            app.quit();
        }
    };

    auto updateSelectionRequest = [&]() {
        QFile requestFile(requestPath);
        const bool requested = requestFile.open(QIODevice::ReadOnly | QIODevice::Text) &&
                               QString::fromUtf8(requestFile.readLine()).trimmed() == QStringLiteral("select_mode");
        if (choiceSubmitted) {
            return;
        }
        if (requested && !selectMode) {
            selectMode = true;
            selectStartedMs = QDateTime::currentMSecsSinceEpoch();
            setSelectionVisible(true);
            updateSelectionCountdown();
        } else if (!requested && selectMode) {
            selectMode = false;
            setSelectionVisible(false);
        }
        updateSelectionCountdown();
    };

    updateFromStatus();
    QTimer statusTimer;
    QObject::connect(&statusTimer, &QTimer::timeout, updateFromStatus);
    statusTimer.start(500);

    updateSelectionRequest();
    QTimer requestTimer;
    QObject::connect(&requestTimer, &QTimer::timeout, updateSelectionRequest);
    requestTimer.start(250);

    if (seconds > 0) {
        QTimer::singleShot(seconds * 1000, &app, &QApplication::quit);
    }

    return app.exec();
}
