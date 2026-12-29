// The window "Replace or Skip Files". "Keep both files" and the sizes and dates are
// there at once. In Windows, they are one click away.
#pragma once
#include "nameconflict.h"
#include <QDialog>
#include <functional>
class QAbstractButton;
class QCheckBox;

class ConflictDialog : public QDialog
{
    Q_OBJECT
public:
    // `answer` runs one time. Esc and the close button are Cancel.
    ConflictDialog(const NameConflict &c, QWidget *parent, std::function<void(ConflictAnswer)> answer);
    ~ConflictDialog() override;
    QAbstractButton *button(ConflictAnswer::What what) const; // for the tests
    QCheckBox *forAll() const { return m_all; }

private:
    void give(ConflictAnswer::What what);
    std::function<void(ConflictAnswer)> m_answer;
    QList<QAbstractButton *> m_buttons;
    QCheckBox *m_all;
};
