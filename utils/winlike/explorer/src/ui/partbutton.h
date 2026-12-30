// A button that its parent draws, because its picture and its colours are a part
// of a larger measured picture. This gives that part a name, a state, the focus
// and the keys. The mouse does not see it, so the parent keeps each click.
#pragma once
#include <QAbstractButton>
#include <QColor>

class PartButton : public QAbstractButton
{
    Q_OBJECT
public:
    PartButton(const QString &name, QWidget *parent);
    void setFrame(const QColor &c) { m_frame = c; update(); } // around the button with the focus

protected:
    void paintEvent(QPaintEvent *) override;
    void keyPressEvent(QKeyEvent *e) override;

private:
    QColor m_frame = Qt::white;
};
