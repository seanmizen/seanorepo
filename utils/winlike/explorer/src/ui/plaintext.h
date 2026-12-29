// Names on the screen are text and never HTML. Qt looks at the text of a tooltip
// and decides by itself, so each tooltip with a name uses this.
#pragma once
#include "location.h"
#include <QStyledItemDelegate>
#include <QTextDocument>

inline QString tipText(const QString &text) { return Qt::mightBeRichText(text) ? Qt::convertFromPlainText(text) : text; }

// The list below a text field. The field gets the real path, and the list shows
// it with the marks of Location::shownName().
class PathDelegate : public QStyledItemDelegate
{
public:
    using QStyledItemDelegate::QStyledItemDelegate;
    QString displayText(const QVariant &value, const QLocale &) const override { return Location::shownName(value.toString()); }
};
