/*
 * ODataValue.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/ODataValue.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// ODataIncrementalStore — values between Core Data and OData.
//
// One place decides how an attribute's value is written in a JSON payload,
// read back from one, and written as a URL literal (JSON Format section
// 7.1, Part 2 section 5.1.1.14). The Edm type comes from the attribute's
// Core Data type, or from userInfo[@"OData.type"] where one Core Data type
// stands for several Edm types: a Date attribute holding an Edm.Date, a
// Double holding an Edm.Duration in seconds, a String holding an
// Edm.TimeOfDay or an Edm.Guid.
//
// Complex values and collections live in Transformable attributes: a
// complex value as a CPDictionary keyed by the service's property names
// (nested for a nested complex value, with "@odata.type" when the value is
// of a derived type), a collection as a CPArray of such values or of
// primitive ones. Members hold what an attribute of their type would: a
// CPDate for an Edm.Date, a CPDecimalNumber for an Edm.Decimal, an
// enumeration's member names; null stays CPNull.
//
// A point on the Earth (Edm.GeographyPoint) is a Transformable attribute
// too, holding an ODataGeographyPoint (ODataGeographyPoint.j), with
// ODataGeographyPointTransformer for its value transformer: a GeoJSON
// Point in a payload, geography'SRID=4326;POINT(lon lat)' in a URL. Or a
// composite attribute marked so, holding the point's coordinates as a
// CPDictionary: latitude, longitude and, where it has the element,
// altitude.
//
// JSON here is what ODataKit's is: a CPDictionary, a CPArray, a string, a
// number, a boolean or CPNull, not JavaScript's own objects. OISJSONValue()
// reads a text into that and OISJSONText() writes it.
//
// JavaScript has one number type, and where ODataKit asks a number whether
// it is a double (objCType), this asks whether it has a fraction: 2.0 is an
// integer here. A boolean is a boolean (typeof), not a number. A number
// holds an integer up to 2^53 exactly; an Edm.Int64 beyond that is rounded
// when it is read. A CPDate holds milliseconds, where ODataKit's NSDate
// keeps the microseconds of an Edm.DateTimeOffset.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "ODataSchema.j"
@import "ODataGeographyPoint.j"

ODataUserInfoType = @"OData.type";  // e.g. @"Edm.Date"

// ODataEdmType
ODataEdmUnknown = 0;
ODataEdmBoolean = 1;
ODataEdmInteger = 2;          // Byte, SByte, Int16, Int32
ODataEdmInt64 = 3;
ODataEdmDecimal = 4;
ODataEdmDouble = 5;           // Single, Double
ODataEdmString = 6;
ODataEdmDateTimeOffset = 7;
ODataEdmDate = 8;
ODataEdmTimeOfDay = 9;        // on a String attribute: "13:20:00"
ODataEdmDuration = 10;        // on a Double attribute: seconds
ODataEdmGuid = 11;
ODataEdmBinary = 12;
ODataEdmEnum = 13;            // a schema enumeration: member names on a String
                              // attribute, member values on an integer one
ODataEdmComplex = 14;         // a schema complex type: a CPDictionary
ODataEdmCollection = 15;      // Collection(...): a CPArray
ODataEdmJSON = 16;            // Org.OData.JSON.V1.JSON or Edm.Untyped: any JSON value, kept as it is
                              // (a Transformable attribute) or as its text (a String one)
ODataEdmGeographyPoint = 17;  // Edm.GeographyPoint: an ODataGeographyPoint (a Transformable attribute
                              // with ODataGeographyPointTransformer) or its coordinates (a composite one),
                              // a GeoJSON Point in JSON

#pragma mark - Calendar arithmetic

// Days since 1970-01-01 of a proleptic Gregorian date, and back (Howard
// Hinnant's algorithms). Done by hand rather than with CPDateFormatter, so
// every platform reads and writes dates the same way, in UTC, whatever the
// locale.
var OISDaysFromCivil = function(y, m, d)
{
    y -= m <= 2 ? 1 : 0;

    var era = Math.trunc((y >= 0 ? y : y - 399) / 400),
        yoe = y - era * 400,
        doy = Math.floor((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5) + d - 1,
        doe = yoe * 365 + Math.floor(yoe / 4) - Math.floor(yoe / 100) + doy;

    return era * 146097 + doe - 719468;
};

// Answers { year, month, day }.
var OISCivilFromDays = function(z)
{
    z += 719468;

    var era = Math.trunc((z >= 0 ? z : z - 146096) / 146097),
        doe = z - era * 146097,
        yoe = Math.floor((doe - Math.floor(doe / 1460) + Math.floor(doe / 36524) - Math.floor(doe / 146096)) / 365),
        doy = doe - (365 * yoe + Math.floor(yoe / 4) - Math.floor(yoe / 100)),
        mp = Math.floor((5 * doy + 2) / 153),
        day = doy - Math.floor((153 * mp + 2) / 5) + 1,
        month = mp < 10 ? mp + 3 : mp - 9;

    return { year: yoe + era * 400 + (month <= 2 ? 1 : 0), month: month, day: day };
};

// What a C string's pointer is there: p.text read at p.at, and past its
// end, no character.
var OISIsDigit = function(p)
{
    var c = p.text.charAt(p.at);

    return c !== "" && c >= "0" && c <= "9";
};

// Reads `count` digits (count 0: one or more): their value, or nil when
// they are not there.
var OISDigits = function(p, count)
{
    var v = 0,
        n = 0;

    while (OISIsDigit(p) && (count == 0 || n < count))
    {
        v = v * 10 + (p.text.charCodeAt(p.at) - 48);
        p.at++;
        n++;
    }

    // CAPPUCCINO: the Objective-J compiler drops the parentheses of a
    // conditional that is another's condition, (a ? b : c) ? d : e, and
    // compiles a ? b : (c ? d : e). Hence the variable.
    var found = count ? n == count : n > 0;

    return found ? v : nil;
};

var OISExpect = function(p, c)
{
    if (p.text.charAt(p.at) !== c)
        return NO;

    p.at++;

    return YES;
};

// printf's %.*g, which JavaScript has not: `precision` significant digits,
// no trailing zeros, an exponent when it is below -4 or not below the
// precision.
var OISFormatG = function(x, precision)
{
    if (isNaN(x))
        return @"nan";

    if (!isFinite(x))
        return x > 0 ? @"inf" : @"-inf";

    if (x === 0)
        return 1 / x < 0 ? @"-0" : @"0";

    var parts = x.toExponential(precision - 1).split("e"),
        exponent = parseInt(parts[1], 10);

    if (exponent < -4 || exponent >= precision)
    {
        var mantissa = parts[0].indexOf(".") >= 0 ? parts[0].replace(/\.?0+$/, "") : parts[0],
            digits = Math.abs(exponent);

        return mantissa + "e" + (exponent < 0 ? "-" : "+") + (digits < 10 ? "0" : "") + digits;
    }

    var s = x.toFixed(precision - 1 - exponent);

    return s.indexOf(".") >= 0 ? s.replace(/\.?0+$/, "") : s;
};

// A number without locale, in the fewest digits that read back as it: 0.1
// is "0.1", not "0.10000000000000001".
var OISDoubleString = function(x)
{
    var s = nil;

    for (var precision = 15; precision <= 17; precision++)
    {
        s = OISFormatG(x, precision);

        if (Number(s) === x)
            break;
    }

    return s;
};

// A decimal written out in full. gnustep-base writes large and small
// NSDecimalNumbers with an exponent (1E-10, 1.23E19) where Apple does not
// (nor does Cappuccino), and a decimal must not have one in a payload
// unless the payload says so (JSON Format section 24, 9d) - nor, in OData
// 4.0, in a URL literal.
var OISPlainDecimalString = function(/* CPDecimalNumber */ number)
{
    var s = [number stringValue],
        e = s.search(/[eE]/);

    if (e < 0)
        return s;

    var exponent = parseInt(s.substring(e + 1), 10) || 0,
        mantissa = s.substring(0, e),
        sign = [mantissa hasPrefix:@"-"] ? @"-" : @"";

    if (sign.length)
        mantissa = mantissa.substring(1);

    var dot = mantissa.indexOf("."),
        point = dot < 0 ? mantissa.length : dot,
        digits = mantissa.replace(".", ""),
        out = sign;

    point += exponent;

    if (point <= 0)
    {
        out += @"0.";

        for (var i = 0; i < -point; i++)
            out += @"0";

        out += digits;
    }
    else if (point >= digits.length)
    {
        out += digits;

        for (var i = digits.length; i < point; i++)
            out += @"0";
    }
    else
        out += digits.substring(0, point) + @"." + digits.substring(point);

    return out;
};

// -longLongValue and -doubleValue, of whatever a value is: a number, a
// boolean, a CPDecimalNumber, or a string holding one (0 when it does not,
// as NSString answers).
var OISLongLong = function(value)
{
    if (typeof value === "string")
        return parseInt(value, 10) || 0;

    return [value longLongValue] || 0;
};

var OISDouble = function(value)
{
    if (typeof value === "string")
    {
        var x = parseFloat(value);

        return isNaN(x) ? 0 : x;
    }

    var x = [value doubleValue];

    return x == nil ? 0 : x;
};

// -longLongValue as text (%lld). A CPDecimalNumber's digits are written as
// they are, so an Edm.Int64 beyond 2^53 kept in one is whole.
var OISIntegerText = function(value)
{
    if ([value isKindOfClass:[CPDecimalNumber class]])
    {
        if ([value isEqual:[CPDecimalNumber notANumber]])
            return @"0";

        var text = OISPlainDecimalString(value).split(".")[0];

        return (text === @"" || text === @"-" || text === @"-0") ? @"0" : text;
    }

    return String(OISLongLong(value));
};

// | and & of two integers. JavaScript's own are of 32 bits, and an
// enumeration's values may be of 64: exact up to 2^53.
var OISBitOr = function(a, b)
{
    return Number(BigInt(a) | BigInt(b));
};

var OISBitAnd = function(a, b)
{
    return Number(BigInt(a) & BigInt(b));
};

#pragma mark - Textual forms

// The textual forms, for anyone who needs them without an attribute.

// DateTimeOffset or Date.
// dateValue / dateTimeOffsetValue (Part 2 ABNF): 2024-03-01, or
// 2024-03-01T12:34[:56[.1234567]] with Z or an offset such as +02:00.
// A CPDate holds milliseconds: what the fraction has beyond them is lost.
function ODataDateFromString(/* CPString */ string)
{
    if (![string isKindOfClass:[CPString class]])
        return nil;

    var p = { text: string, at: 0 },
        sign = OISExpect(p, "-") ? -1 : 1,
        start = p.at,
        year = OISDigits(p, 0),
        month,
        day;

    if (year === nil || p.at - start < 4)
        return nil;

    if (!OISExpect(p, "-") || (month = OISDigits(p, 2)) === nil || !OISExpect(p, "-") || (day = OISDigits(p, 2)) === nil)
        return nil;

    if (month < 1 || month > 12 || day < 1 || day > 31)
        return nil;

    var seconds = OISDaysFromCivil(sign * year, month, day) * 86400.0;

    if (p.at >= string.length)
        return [CPDate dateWithTimeIntervalSince1970:seconds];

    var hour,
        minute,
        second = 0;

    if (!OISExpect(p, "T") && !OISExpect(p, "t"))
        return nil;

    if ((hour = OISDigits(p, 2)) === nil || !OISExpect(p, ":") || (minute = OISDigits(p, 2)) === nil)
        return nil;

    var fraction = 0;

    if (OISExpect(p, ":"))
    {
        if ((second = OISDigits(p, 2)) === nil)
            return nil;

        if (OISExpect(p, "."))
        {
            var scale = 0.1;

            if (!OISIsDigit(p))
                return nil;

            while (OISIsDigit(p))
            {
                fraction += (string.charCodeAt(p.at) - 48) * scale;
                scale /= 10;
                p.at++;
            }
        }
    }

    if (hour > 23 || minute > 59 || second > 60)
        return nil;

    seconds += hour * 3600.0 + minute * 60.0 + second + fraction;

    if (OISExpect(p, "Z") || OISExpect(p, "z"))
    {
        // UTC
    }
    else if (string.charAt(p.at) === "+" || string.charAt(p.at) === "-")
    {
        var offsetSign = string.charAt(p.at) === "-" ? -1 : 1,
            offsetHour,
            offsetMinute;

        p.at++;

        if ((offsetHour = OISDigits(p, 2)) === nil || !OISExpect(p, ":") || (offsetMinute = OISDigits(p, 2)) === nil)
            return nil;

        seconds -= offsetSign * (offsetHour * 3600.0 + offsetMinute * 60.0);
    }
    else
        return nil;

    return p.at >= string.length ? [CPDate dateWithTimeIntervalSince1970:seconds] : nil;
}

// %02d, %04d, %06d.
var OISPadded = function(n, width)
{
    var s = String(n);

    while (s.length < width)
        s = @"0" + s;

    return s;
};

var OISYear = function(year)
{
    return year < 0 ? @"-" + OISPadded(-year, 4) : OISPadded(year, 4);
};

// UTC, fraction only when there is one.
function ODataDateTimeOffsetString(/* CPDate */ date)
{
    var t = [date timeIntervalSince1970],
        whole = Math.floor(t),
        // Microseconds: what a double holds of a present-day date, and more than
        // most services keep. (A CPDate has milliseconds to give.)
        micros = Math.round((t - whole) * 1e6);

    if (micros >= 1000000)
    {
        whole += 1;
        micros -= 1000000;
    }

    var days = Math.floor(whole / 86400.0),
        secs = whole - days * 86400,
        civil = OISCivilFromDays(days),
        out = OISYear(civil.year) + @"-" + OISPadded(civil.month, 2) + @"-" + OISPadded(civil.day, 2) + @"T" +
              OISPadded(Math.floor(secs / 3600), 2) + @":" + OISPadded(Math.floor(secs / 60) % 60, 2) + @":" + OISPadded(secs % 60, 2);

    if (micros)
    {
        var fraction = OISPadded(micros, 6);

        while ([fraction hasSuffix:@"0"])
            fraction = fraction.substring(0, fraction.length - 1);

        out += @"." + fraction;
    }

    out += @"Z";

    return out;
}

// The UTC calendar day.
function ODataDateString(/* CPDate */ date)
{
    var days = Math.floor([date timeIntervalSince1970] / 86400.0),
        civil = OISCivilFromDays(days);

    return OISYear(civil.year) + @"-" + OISPadded(civil.month, 2) + @"-" + OISPadded(civil.day, 2);
}

// Seconds.
// durationValue: [-]P[nD][T[nH][nM][n[.n]S]]
function ODataDurationFromString(/* CPString */ string)
{
    if (![string isKindOfClass:[CPString class]])
        return nil;

    var p = { text: string, at: 0 },
        sign = OISExpect(p, "-") ? -1 : 1;

    if (!OISExpect(p, "P"))
        return nil;

    var total = 0,
        time = NO,
        any = NO;

    while (p.at < string.length)
    {
        if (OISExpect(p, "T"))
        {
            if (time)
                return nil;

            time = YES;
            continue;
        }

        var numberStart = p.at;

        while (OISIsDigit(p) || string.charAt(p.at) === ".")
            p.at++;

        if (p.at == numberStart)
            return nil;

        var n = parseFloat(string.substring(numberStart, p.at)) || 0,
            unit = string.charAt(p.at++);

        if (unit === "D" && !time)
            total += n * 86400;
        else if (unit === "H" && time)
            total += n * 3600;
        else if (unit === "M" && time)
            total += n * 60;
        else if (unit === "S" && time)
            total += n;
        else
            return nil;

        any = YES;
    }

    return any ? sign * total : nil;
}

function ODataDurationString(/* double */ seconds)
{
    var sign = seconds < 0 ? @"-" : @"";

    return sign + @"PT" + OISDoubleString(Math.abs(seconds)) + @"S";
}

// base64url or base64.
// binaryValue is base64url (RFC 4648 section 5). Some services, Northwind
// among them, send plain base64; both read. What is no base64 character (a
// line's end) is left out, and what then cannot be base64 is nil.
function ODataDataFromBase64(/* CPString */ string)
{
    if (![string isKindOfClass:[CPString class]])
        return nil;

    var s = string.replace(/-/g, "+").replace(/_/g, "/").replace(/[^A-Za-z0-9+\/]/g, "");

    if (s.length % 4 == 1)
        return nil;

    // CAPPUCCINO: a CPData made of an empty base64 text (or +data, of
    // nothing) throws "Can't convert data to string" when asked its length,
    // its bytes or its text: CFData takes "" for no contents. One made of
    // an empty raw string does not.
    if (!s.length)
        return [CPData dataWithRawString:@""];

    while (s.length % 4)
        s += @"=";

    return [CPData dataWithBase64:s];
}

function ODataBase64URLString(/* CPData */ data)
{
    var s = [data base64].replace(/\+/g, "-").replace(/\//g, "_");

    while ([s hasSuffix:@"="])
        s = s.substring(0, s.length - 1);

    return s;
}

// A type name from @odata.type: "#NS.Type", "NS.Type", or a context URL
// ending in "#NS.Type", as NS.Type.
function ODataTypeNameFromControlInformation(/* CPString */ value)
{
    // "#NS.Type", "NS.Type" (4.01), or a URL ending in it: .../$metadata#NS.Type.
    var hash = value.lastIndexOf("#");

    return hash < 0 ? value : value.substring(hash + 1);
}

#pragma mark - The coder

var OISEdmTypesByName = nil;

var OISEdmTypeNamed = function(/* CPString */ declared)
{
    if (![declared isKindOfClass:[CPString class]])
        return ODataEdmUnknown;

    if (!OISEdmTypesByName)
    {
        OISEdmTypesByName = {
            "Edm.Boolean": ODataEdmBoolean,
            "Edm.Byte": ODataEdmInteger, "Edm.SByte": ODataEdmInteger,
            "Edm.Int16": ODataEdmInteger, "Edm.Int32": ODataEdmInteger,
            "Edm.Int64": ODataEdmInt64,
            "Edm.Decimal": ODataEdmDecimal,
            "Edm.Single": ODataEdmDouble, "Edm.Double": ODataEdmDouble,
            "Edm.String": ODataEdmString,
            "Edm.DateTimeOffset": ODataEdmDateTimeOffset,
            "Edm.Date": ODataEdmDate,
            "Edm.TimeOfDay": ODataEdmTimeOfDay,
            "Edm.Duration": ODataEdmDuration,
            "Edm.Guid": ODataEdmGuid,
            "Edm.Binary": ODataEdmBinary,
            "Org.OData.JSON.V1.JSON": ODataEdmJSON, "JSON.JSON": ODataEdmJSON,
            "Edm.Untyped": ODataEdmJSON,
            "Edm.GeographyPoint": ODataEdmGeographyPoint
        };
    }

    if (Object.prototype.hasOwnProperty.call(OISEdmTypesByName, declared))
        return OISEdmTypesByName[declared];

    return ODataEdmUnknown;
};

var OISEdmTypeOfCoreDataType = function(/* CPAttributeDescription */ attribute)
{
    switch ([attribute attributeType])
    {
        case CPInteger16AttributeType:
        case CPInteger32AttributeType:
            return ODataEdmInteger;

        case CPInteger64AttributeType:
            return ODataEdmInt64;

        case CPDecimalAttributeType:
            return ODataEdmDecimal;

        case CPDoubleAttributeType:
        case CPFloatAttributeType:
            return ODataEdmDouble;

        case CPStringAttributeType:
            return ODataEdmString;

        case CPBooleanAttributeType:
            return ODataEdmBoolean;

        case CPDateAttributeType:
            return ODataEdmDateTimeOffset;

        case CPBinaryDataAttributeType:
            return ODataEdmBinary;

        default:
            return [attribute attributeType] == CPUUIDAttributeType ? ODataEdmGuid : ODataEdmUnknown;
    }
};

// PORT: a payload is read into plain JavaScript objects (ODataTransport.j);
// the coder's JSON is NSJSONSerialization's, dictionaries and CPNull. A
// value of a payload as the coder reads it.
function OISJSONObjects(value)
{
    if (value === null || value === undefined)
        return [CPNull null];

    if (Array.isArray(value))
    {
        var array = [];

        for (var i = 0; i < value.length; i++)
            array.push(OISJSONObjects(value[i]));

        return array;
    }

    if (typeof value === "object" && !value.isa)
    {
        var dictionary = [CPMutableDictionary dictionary];

        for (var key in value)
            if (Object.prototype.hasOwnProperty.call(value, key) && key !== "__proto__")
                [dictionary setObject:OISJSONObjects(value[key]) forKey:key];

        return dictionary;
    }

    return value;
}

// Any JSON value as its text, a lone string or number too; nil for what is
// no JSON (a date, a number that is not finite).
// PORT: Cappuccino has no NSJSONSerialization, and JSON.stringify() knows
// neither a CPDictionary nor CPNull, nor writes a CPDecimalNumber's digits:
// the text is written here. A global, as OISError() is, for whoever writes
// a payload.
function OISJSONText(value)
{
    if (value === nil || value === undefined)
        return nil;

    if (value === [CPNull null])
        return @"null";

    if (typeof value === "boolean")
        return value ? @"true" : @"false";

    if (typeof value === "number")
        return isFinite(value) ? String(value) : nil;

    if (typeof value === "string")
        return JSON.stringify(value);

    /* a plain JavaScript object, as a payload is read and written */
    if (!value.isa)
    {
        if (typeof value !== "object")
            return nil;

        var names = Object.keys(value),
            written = [];

        for (var n = 0; n < names.length; n++)
        {
            var text = OISJSONText(value[names[n]] === null ? [CPNull null] : value[names[n]]);

            if (text === nil)
                return nil;

            written.push(JSON.stringify(names[n]) + @":" + text);
        }

        return @"{" + written.join(",") + @"}";
    }

    if ([value isKindOfClass:[CPDecimalNumber class]])
        return [value isEqual:[CPDecimalNumber notANumber]] ? nil : OISPlainDecimalString(value);

    if ([value isKindOfClass:[CPArray class]])
    {
        var items = [];

        for (var i = 0; i < value.length; i++)
        {
            var item = OISJSONText(value[i]);

            if (item === nil)
                return nil;

            items.push(item);
        }

        return @"[" + items.join(",") + @"]";
    }

    if ([value isKindOfClass:[CPDictionary class]])
    {
        var keys = [value allKeys],
            members = [];

        for (var i = 0; i < keys.length; i++)
        {
            var member = OISJSONText([value objectForKey:keys[i]]);

            if (typeof keys[i] !== "string" || member === nil)
                return nil;

            members.push(JSON.stringify(keys[i]) + @":" + member);
        }

        return @"{" + members.join(",") + @"}";
    }

    return nil;
}

// PORT: and back, NSJSONSerialization's +JSONObjectWithData:options:error:
// with NSJSONReadingAllowFragments: the value a JSON text holds, CPNull for
// null, or nil when the text is no JSON.
function OISJSONValue(/* CPString */ text)
{
    if (typeof text !== "string")
        return nil;

    var convert = function(value)
    {
        if (value === null)
            return [CPNull null];

        if (Array.isArray(value))
        {
            var items = [];

            for (var i = 0; i < value.length; i++)
                items.push(convert(value[i]));

            return items;
        }

        if (typeof value === "object")
        {
            var members = [CPMutableDictionary dictionary];

            for (var key in value)
            {
                if (Object.prototype.hasOwnProperty.call(value, key))
                    [members setObject:convert(value[key]) forKey:key];
            }

            return members;
        }

        return value;
    };

    try
    {
        return convert(JSON.parse(text));
    }
    catch (e)
    {
        return nil;
    }
}

/* The functions ODataKit has between the coder's methods come here, before
   the class, in their order: Objective-J has methods only between
   @implementation and @end. */

var OISIsIntegerAttribute = function(/* CPAttributeDescription */ attribute)
{
    var t = [attribute attributeType];

    return t == CPInteger16AttributeType || t == CPInteger32AttributeType || t == CPInteger64AttributeType;
};

// enumValue: member names, or member values, joined by commas for flags
// ("Red,Blue"). As a number, the members' values or'ed together.
var OISEnumNumber = function(/* ODataSchemaEnumType */ type, /* CPString */ text)
{
    var total = 0,
        parts = text.split(",");

    for (var i = 0; i < parts.length; i++)
    {
        var member = parts[i].replace(/^[ \t]+|[ \t]+$/g, ""),
            value = [[type values] objectForKey:member];

        if (value == nil)
        {
            if (!/^\s*[+-]?[0-9]+$/.test(member))
                return nil;

            value = parseInt(member, 10);
        }

        total = OISBitOr(total, OISLongLong(value));
    }

    return total;
};

// Member names as the enumeration spells them: red,BLUE is Red,Blue.
var OISEnumSpelling = function(/* ODataSchemaEnumType */ type, /* CPString */ text)
{
    if (!type || ![text isKindOfClass:[CPString class]])
        return text;

    var members = [],
        parts = text.split(",");

    for (var i = 0; i < parts.length; i++)
    {
        var trimmed = parts[i].replace(/^[ \t]+|[ \t]+$/g, "");

        members.push(ODataSchemaSpelling(trimmed, [type memberNames]));
    }

    return members.join(",");
};

// A number as member names: the member with that value, or for flags, the
// members whose bits make it up. A value no member names stays a number.
var OISEnumText = function(/* ODataSchemaEnumType */ type, /* CPNumber */ number)
{
    var n = OISLongLong(number),
        names = [type memberNames] || [];

    for (var i = 0; i < names.length; i++)
    {
        if (OISLongLong([[type values] objectForKey:names[i]]) == n)
            return names[i];
    }

    if ([type isFlags] && n > 0)
    {
        var members = [],
            covered = 0;

        for (var i = 0; i < names.length; i++)
        {
            var bits = OISLongLong([[type values] objectForKey:names[i]]);

            if (bits && OISBitAnd(n, bits) == bits)
            {
                members.push(names[i]);
                covered = OISBitOr(covered, bits);
            }
        }

        if (covered == n)
            return members.join(",");
    }

    return [number stringValue];
};

// An enumeration value's number, from member names and numbers
// ("Red,Blue", "Red, 4"); nil for text that is neither.
function ODataEnumValue(/* ODataSchemaEnumType */ type, /* CPString */ text)
{
    return [text isKindOfClass:[CPString class]] ? OISEnumNumber(type, text) : nil;
}

// A number as its canonical text: the member with that value, or for
// flags, the members whose bits make it up, in declaration order; a value
// no member names stays a number. One value, one text, so an enumeration
// kept as text compares as its values do.
function ODataEnumText(/* ODataSchemaEnumType */ type, /* CPNumber */ value)
{
    return OISEnumText(type, value);
}

// A number with no fraction is an integer, where ODataKit asks the
// NSNumber whether it was made of a double: 2.0 is an Edm.Int64 here.
var OISEdmTypeOfValue = function(value)
{
    if (typeof value === "boolean")
        return ODataEdmBoolean;

    if ([value isKindOfClass:[CPDecimalNumber class]])
        return ODataEdmDecimal;

    if (typeof value === "number")
        return Number.isInteger(value) ? ODataEdmInt64 : ODataEdmDouble;

    if ([value isKindOfClass:[CPDate class]])
        return ODataEdmDateTimeOffset;

    if ([value isKindOfClass:[CPUUID class]])
        return ODataEdmGuid;

    if ([value isKindOfClass:[CPData class]])
        return ODataEdmBinary;

    if ([value isKindOfClass:[CPDictionary class]])
        return ODataEdmComplex;

    if ([value isKindOfClass:[ODataGeographyPoint class]])
        return ODataEdmGeographyPoint;

    if ([value isKindOfClass:[CPArray class]] || [value isKindOfClass:[CPSet class]] || [value isKindOfClass:[CPOrderedSet class]])
        return ODataEdmCollection;

    return ODataEdmString;
};

// An integer beyond 2^53 is rounded: a number is all there is to hold it.
var OISInteger = function(json)
{
    if ([json isKindOfClass:[CPNumber class]])
        return OISLongLong(json);

    if (![json isKindOfClass:[CPString class]])
        return nil;

    return /^\s*[+-]?[0-9]+$/.test(json) ? parseInt(json, 10) : nil;
};

// A decimal from JSON: a number a parser made a double of by the text it
// was written as (the shortest that reads back as it: 68.4, where the
// double's -decimalValue is 68.40000000000001), so that a decimal sent
// as 68.4 is kept as 68.4.
var OISDecimal = function(json)
{
    if ([json isKindOfClass:[CPDecimalNumber class]])
        return json;

    if (typeof json === "boolean")
        return json ? [CPDecimalNumber one] : [CPDecimalNumber zero];

    if (typeof json === "number")
        return isFinite(json) ? [CPDecimalNumber decimalNumberWithString:OISDoubleString(json)] : [CPDecimalNumber notANumber];

    if (![json isKindOfClass:[CPString class]])
        return nil;

    var d = [CPDecimalNumber decimalNumberWithString:json];

    return [d isEqual:[CPDecimalNumber notANumber]] ? nil : d;
};

// Whether JSON is written as a value of the type is: a string for a
// string, a number for a number (or, of an Int64 or a Decimal, the string
// IEEE754Compatible makes of it), true or false for a boolean. null is of
// every type. What the text says (a date that is none) is the decoding's
// to find.
var OISJSONIsOfType = function(json, /* ODataEdmType */ edm)
{
    if (json == nil || json === [CPNull null])
        return YES;

    var boolean = typeof json === "boolean",
        number = typeof json === "number" || (!boolean && [json isKindOfClass:[CPNumber class]]),
        string = typeof json === "string" || [json isKindOfClass:[CPString class]];

    switch (edm)
    {
        case ODataEdmBoolean:
            return boolean;

        case ODataEdmInteger:
        case ODataEdmInt64:
            if (string)
                return OISInteger(json) != nil;

            return number && [json doubleValue] == Math.floor([json doubleValue]);

        case ODataEdmDecimal:
            return number || (string && OISDecimal(json) != nil);

        case ODataEdmDouble:
            return number || json === @"INF" || json === @"-INF" || json === @"NaN";

        case ODataEdmString:
        case ODataEdmDateTimeOffset:
        case ODataEdmDate:
        case ODataEdmTimeOfDay:
        case ODataEdmDuration:
        case ODataEdmGuid:
        case ODataEdmBinary:
            return string;

        case ODataEdmEnum:
            return string || number;

        case ODataEdmComplex:
            return [json isKindOfClass:[CPDictionary class]];

        case ODataEdmCollection:
            return [json isKindOfClass:[CPArray class]];

        case ODataEdmJSON:
        case ODataEdmUnknown:
            return YES;
    }

    return YES;
};

var OISElementType = function(/* CPString */ typeName)
{
    if ([typeName hasPrefix:@"Collection("] && [typeName hasSuffix:@")"])
        return typeName.substring(11, typeName.length - 1);

    return nil;
};

// A type annotation's name, qualified: #Int32 is Edm.Int32, and
// #Collection(Int32) Collection(Edm.Int32).
var OISAnnotatedTypeName = function(annotation)
{
    if (![annotation isKindOfClass:[CPString class]])
        return nil;

    var name = ODataTypeNameFromControlInformation(annotation),
        element = OISElementType(name);

    if (element)
        return element.indexOf(".") < 0 ? @"Collection(Edm." + element + @")" : name;

    return name.indexOf(".") < 0 ? @"Edm." + name : name;
};

@implementation ODataValueCoder : CPObject
{
    // Int64 and Decimal as JSON strings, both ways, so neither goes through a
    // double (JSON Format section 3.2). The store asks for this format with
    // IEEE754Compatible=true; reading accepts numbers and strings either way.
    BOOL        _IEEE754Compatible @accessors(property=IEEE754Compatible);

    // A collection is read only if each of its elements is written as a
    // value of its element type is, and is one: a number among
    // Collection(Edm.String)'s, or a date that is none, makes the whole
    // collection no value (nil), where otherwise the number is taken as its
    // text and the date left out as null. A point with an altitude is none for
    // a composite attribute with no element to keep it in, where otherwise the
    // altitude is left out. A service's coder checks what it is
    // sent; a client's, NO (the default), reads what it is given.
    BOOL        _checksElements @accessors(property=checksElements);

    // A collection with no value (nil) is written as the empty one, which is
    // what OData has in place of a null collection (CSDL section 7.2.1 has
    // Nullable say it of the elements). A service's coder does; a client's, NO
    // (the default), writes null as of any other attribute, and the store
    // leaves it out of what it sends.
    BOOL        _writesNoCollectionAsEmpty @accessors(property=writesNoCollectionAsEmpty);

    // The service's schema, and the type it declares for an attribute (set by
    // ODataPropertyMapper). With them, an attribute's Edm type is its
    // userInfo's, else the schema's, else its Core Data type's.
    ODataSchema _schema @accessors(property=schema);
    // A function of an attribute, answering its type's name or nil.
    Function    _declaredTypeForAttribute @accessors(property=declaredTypeForAttribute);
}

// By userInfo[@"OData.type"] and the Core Data type alone.
+ (ODataEdmType)edmTypeForAttribute:(CPAttributeDescription)attribute
{
    if (!attribute)
        return ODataEdmUnknown;

    var declared = [[attribute userInfo] objectForKey:ODataUserInfoType],
        type = OISEdmTypeNamed(declared);

    if (type == ODataEdmUnknown && [declared isKindOfClass:[CPString class]] && [declared hasPrefix:@"Collection("])
        type = ODataEdmCollection;

    return type != ODataEdmUnknown ? type : OISEdmTypeOfCoreDataType(attribute);
}

// The Edm type a type name stands for; complex types and enumerations by
// the schema.
- (ODataEdmType)edmTypeNamed:(CPString)typeName
{
    if (![typeName isKindOfClass:[CPString class]] || !typeName.length)
        return ODataEdmUnknown;

    if ([typeName hasPrefix:@"Collection("] && [typeName hasSuffix:@")"])
        return ODataEdmCollection;

    if ([[self schema] enumTypeNamed:typeName])
        return ODataEdmEnum;

    if ([[self schema] complexTypeNamed:typeName])
        return ODataEdmComplex;

    return OISEdmTypeNamed(typeName);
}

// The type's name, qualified where the schema knows it: userInfo's, else
// the schema's; nil when neither says.
- (CPString)typeNameOfAttribute:(CPAttributeDescription)attribute
{
    if (!attribute)
        return nil;

    var explicit = [[attribute userInfo] objectForKey:ODataUserInfoType];

    if ([explicit isKindOfClass:[CPString class]] && explicit.length)
        return [self schema] ? [[self schema] qualifiedName:explicit] : explicit;

    return [self declaredTypeForAttribute] ? [self declaredTypeForAttribute](attribute) : nil;
}

- (ODataEdmType)edmTypeOfAttribute:(CPAttributeDescription)attribute
{
    if (!attribute)
        return ODataEdmUnknown;

    var explicit = [[attribute userInfo] objectForKey:ODataUserInfoType],
        type = [self edmTypeNamed:explicit];

    if (type != ODataEdmUnknown)
        return type;

    var declared = [self declaredTypeForAttribute] ? [self declaredTypeForAttribute](attribute) : nil;

    type = [self edmTypeNamed:declared];

    if (type != ODataEdmUnknown)
        return type;

    return OISEdmTypeOfCoreDataType(attribute);
}

// The type name an attribute's value is coded by: its own, or with neither
// userInfo nor schema to say, none.
- (CPString)codingTypeNameOfAttribute:(CPAttributeDescription)attribute
{
    var explicit = [[attribute userInfo] objectForKey:ODataUserInfoType];

    if ([self edmTypeNamed:explicit] != ODataEdmUnknown)
        return [self typeNameOfAttribute:attribute];

    var declared = [self declaredTypeForAttribute] ? [self declaredTypeForAttribute](attribute) : nil;

    return [self edmTypeNamed:declared] != ODataEdmUnknown ? declared : nil;
}

// A complex value's type: the one it names in @odata.type (4.01: @type),
// when that is the declared type or derives from it, else the declared one.
- (ODataSchemaComplexType)complexTypeOf:(CPDictionary)value declared:(CPString)typeName
{
    var declared = [[self schema] complexTypeNamed:typeName],
        named = [value objectForKey:@"@odata.type"];

    if (![named isKindOfClass:[CPString class]])
        return declared;

    var name = ODataTypeNameFromControlInformation(named),
        actual = [[self schema] complexTypeNamed:name];

    for (var t = actual; t; t = [t baseType] ? [[self schema] complexTypeNamed:[t baseType]] : nil)
    {
        if (!declared || [[t qualifiedName] isEqualToString:[declared qualifiedName]])
            return actual;
    }

    return declared;
}

#pragma mark Reading

- (id)decode:(id)json edm:(ODataEdmType)edm typeName:(CPString)typeName
     enumAsInteger:(BOOL)enumAsInteger asUUID:(BOOL)asUUID
{
    if (json == nil || json === [CPNull null])
        return [CPNull null];

    switch (edm)
    {
        case ODataEdmJSON:
            return json;

        case ODataEdmBoolean:
            return [json isKindOfClass:[CPNumber class]] ? !![json boolValue] : nil;

        case ODataEdmInteger:
        case ODataEdmInt64:
            return OISInteger(json);

        case ODataEdmDecimal:
            return OISDecimal(json);

        case ODataEdmDouble:
            if ([json isKindOfClass:[CPNumber class]])
                return OISDouble(json);

            if (json === @"INF")
                return Infinity;

            if (json === @"-INF")
                return -Infinity;

            if (json === @"NaN")
                return NaN;

            return [json isKindOfClass:[CPString class]] ? OISDouble(json) : nil;

        case ODataEdmString:
        case ODataEdmTimeOfDay:
            return [json isKindOfClass:[CPString class]] ? json : [json description];

        case ODataEdmDateTimeOffset:
        case ODataEdmDate:
            return [json isKindOfClass:[CPString class]] ? ODataDateFromString(json) : nil;

        case ODataEdmDuration:
            return [json isKindOfClass:[CPString class]] ? ODataDurationFromString(json) : nil;

        case ODataEdmGuid:
            if (![json isKindOfClass:[CPString class]])
                return nil;

            return asUUID ? [[CPUUID alloc] initWithUUIDString:json] : json;

        case ODataEdmBinary:
            return [json isKindOfClass:[CPString class]] ? ODataDataFromBase64(json) : nil;

        case ODataEdmEnum:
            var type = [[self schema] enumTypeNamed:typeName];

            if (enumAsInteger)
            {
                return [json isKindOfClass:[CPNumber class]] ? json
                     : ([json isKindOfClass:[CPString class]] && type ? OISEnumNumber(type, json) : nil);
            }

            if ([json isKindOfClass:[CPNumber class]] && type)
                return OISEnumText(type, json);

            if (![json isKindOfClass:[CPString class]])
                return [json description];

            // Kept as its canonical text: Blue,Red and 3 are Red,Blue.
            var number = type ? OISEnumNumber(type, json) : nil;

            return number != nil ? OISEnumText(type, number) : json;

        case ODataEdmComplex:
            if (![json isKindOfClass:[CPDictionary class]])
                return nil;

            var type = [self complexTypeOf:json declared:typeName],
                value = [CPMutableDictionary dictionary],
                keys = [json allKeys];

            for (var i = 0; i < keys.length; i++)
            {
                var key = keys[i],
                    member = [json objectForKey:key];

                if (key === @"@odata.type")
                {
                    // Only a type other than the declared one is worth keeping.
                    if (type && ![[type qualifiedName] isEqualToString:[[self schema] qualifiedName:typeName]])
                        [value setObject:@"#" + [type qualifiedName] forKey:@"@odata.type"];

                    continue;
                }

                if (key.indexOf("@") >= 0)
                    continue;  // annotations

                var property = type ? [[self schema] property:key ofComplexType:type] : nil,
                    // A member the schema does not declare (an open type's) is kept as
                    // it came.
                    // A point inside a complex value stays the GeoJSON it came as: the
                    // dictionary is archived as a property list, which a point is not.
                    typed = property && [self edmTypeNamed:OISElementType([property type]) || [property type]] != ODataEdmGeographyPoint,
                    decoded = typed ? [self valueForJSON:member typeName:[property type]] : member;

                if (decoded != nil)
                    [value setObject:decoded forKey:key];
            }

            return value;

        case ODataEdmCollection:
            if (![json isKindOfClass:[CPArray class]])
                return nil;

            var element = OISElementType(typeName),
                elementEdm = element ? [self edmTypeNamed:element] : ODataEdmUnknown,
                values = [CPMutableArray array];

            for (var i = 0; i < json.length; i++)
            {
                if ([self checksElements] && !OISJSONIsOfType(json[i], elementEdm))
                    return nil;

                var decoded = element ? [self valueForJSON:json[i] typeName:element] : json[i];

                if (decoded == nil && [self checksElements])
                    return nil;

                [values addObject:decoded != nil ? decoded : [CPNull null]];
            }

            return values;

        case ODataEdmGeographyPoint:
            // A GeoJSON Point, or no value: what is none is refused.
            return [ODataGeographyPoint pointWithJSON:json];

        case ODataEdmUnknown:
            return json;
    }

    return json;
}

// The Core Data value for a JSON value, CPNull for null, or nil when the
// JSON cannot be one (a date that does not parse, say).
- (id)coreDataValueForJSON:(id)json attribute:(CPAttributeDescription)attribute
{
    if ([self edmTypeOfAttribute:attribute] == ODataEdmJSON)
    {
        if (json == nil || json === [CPNull null])
            return [CPNull null];

        if ([attribute attributeType] != CPStringAttributeType)
            return json;

        var text = OISJSONText(json);

        return text != nil ? text : [CPNull null];
    }

    var value = [self decode:json edm:[self edmTypeOfAttribute:attribute] typeName:[self codingTypeNameOfAttribute:attribute]
               enumAsInteger:OISIsIntegerAttribute(attribute) asUUID:[attribute attributeType] == CPUUIDAttributeType];

    if (![value isKindOfClass:[ODataGeographyPoint class]] || ![ODataGeographyPoint isKeptInCompositeAttribute:attribute])
        return value;

    // A point kept as its coordinates. Without an element for the altitude,
    // one is refused where values are checked (a service's write would lose
    // it and say nothing), and left out elsewhere.
    var coordinates = [value coordinates];

    if ([coordinates objectForKey:@"altitude"] != nil && ![ODataGeographyPoint altitudeIsKeptInCompositeAttribute:attribute])
    {
        if ([self checksElements])
            return nil;

        [coordinates removeObjectForKey:@"altitude"];
    }

    return coordinates;
}

// The same, for a value of a named type rather than an attribute's: a
// member of a complex value, an element of a collection.
- (id)valueForJSON:(id)json typeName:(CPString)typeName
{
    return [self decode:json edm:[self edmTypeNamed:typeName] typeName:typeName enumAsInteger:NO asUUID:NO];
}

#pragma mark Writing

- (id)encode:(id)value edm:(ODataEdmType)edm typeName:(CPString)typeName
{
    if (value == nil || value === [CPNull null])
        return edm == ODataEdmCollection && [self writesNoCollectionAsEmpty] ? [] : [CPNull null];

    if (edm == ODataEdmUnknown)
        edm = OISEdmTypeOfValue(value);

    switch (edm)
    {
        case ODataEdmJSON:
            return value;

        case ODataEdmBoolean:
            // A real JSON boolean: 0 set on a Boolean attribute would be written 0.
            return !![value boolValue];

        case ODataEdmInteger:
            return OISLongLong(value);

        case ODataEdmInt64:
            // Its digits, where a CPDecimalNumber holds more of them than a
            // number can.
            return [self IEEE754Compatible] ? OISIntegerText(value) : OISLongLong(value);

        case ODataEdmDecimal:
            var d = OISDecimal(value) || [CPDecimalNumber zero];

            return [self IEEE754Compatible] ? OISPlainDecimalString(d) : d;

        case ODataEdmDouble:
            // JSON has no NaN or infinity; OData writes them as strings.
            var x = OISDouble(value);

            if (isNaN(x))
                return @"NaN";

            if (!isFinite(x))
                return x > 0 ? @"INF" : @"-INF";

            return x;

        case ODataEdmString:
        case ODataEdmTimeOfDay:
            return [value isKindOfClass:[CPString class]] ? value : [value description];

        case ODataEdmDateTimeOffset:
            return [value isKindOfClass:[CPDate class]] ? ODataDateTimeOffsetString(value) : value;

        case ODataEdmDate:
            return [value isKindOfClass:[CPDate class]] ? ODataDateString(value) : value;

        case ODataEdmDuration:
            return ODataDurationString(OISDouble(value));

        case ODataEdmGuid:
            return [value isKindOfClass:[CPUUID class]] ? [value UUIDString] : value;

        case ODataEdmBinary:
            return [value isKindOfClass:[CPData class]] ? ODataBase64URLString(value) : value;

        case ODataEdmEnum:
            var type = [[self schema] enumTypeNamed:typeName];

            if ([value isKindOfClass:[CPNumber class]])
                return type ? OISEnumText(type, value) : [value stringValue];

            return OISEnumSpelling(type, [value description]);

        case ODataEdmComplex:
            if (![value isKindOfClass:[CPDictionary class]])
                return value;

            var type = [self complexTypeOf:value declared:typeName],
                json = [CPMutableDictionary dictionary],
                keys = [value allKeys];

            for (var i = 0; i < keys.length; i++)
            {
                var key = keys[i];

                if ([key hasPrefix:@"@"])
                {
                    if (key === @"@odata.type")
                        [json setObject:[value objectForKey:key] forKey:key];

                    continue;
                }

                var property = type ? [[self schema] property:key ofComplexType:type] : nil;

                [json setObject:[self JSONForValue:[value objectForKey:key] typeName:[property type]] forKey:key];
            }

            return json;

        case ODataEdmCollection:
            var element = OISElementType(typeName),
                items = value;

            if ([items isKindOfClass:[CPOrderedSet class]])
                items = [items array];
            else if ([items isKindOfClass:[CPSet class]])
                items = [items allObjects];

            if (![items isKindOfClass:[CPArray class]])
                return value;

            var json = [CPMutableArray array];

            for (var i = 0; i < items.length; i++)
                [json addObject:[self JSONForValue:items[i] typeName:element]];

            return json;

        case ODataEdmGeographyPoint:
            // A composite attribute's: its coordinates (GeoJSON, inside a complex
            // value, is written as it is).
            if ([value isKindOfClass:[CPDictionary class]] && [value objectForKey:@"coordinates"] == nil)
            {
                value = [ODataGeographyPoint pointWithCoordinates:value];

                if (!value)
                    return [CPNull null];
            }

            return [value isKindOfClass:[ODataGeographyPoint class]] ? [value JSONValue] : value;

        case ODataEdmUnknown:
            return value;
    }

    return value;
}

// The JSON value for a Core Data value; CPNull for nil (but see
// writesNoCollectionAsEmpty).
- (id)JSONForCoreDataValue:(id)value attribute:(CPAttributeDescription)attribute
{
    if ([self edmTypeOfAttribute:attribute] == ODataEdmJSON)
    {
        if (value == nil || value === [CPNull null])
            return [CPNull null];

        if ([attribute attributeType] != CPStringAttributeType)
            return value;

        var json = OISJSONValue(value);

        return json != nil ? json : value;
    }

    return [self encode:value edm:[self edmTypeOfAttribute:attribute] typeName:[self codingTypeNameOfAttribute:attribute]];
}

- (id)JSONForValue:(id)value typeName:(CPString)typeName
{
    return [self encode:value edm:[self edmTypeNamed:typeName] typeName:typeName];
}

#pragma mark Dynamic properties

// Dynamic properties, an open type's, which no schema types (JSON Format
// section 4.6.3). The type a value is written as where its JSON does not
// tell it: Edm.DateTimeOffset for a CPDate, Edm.Decimal, Edm.Int32 or
// Edm.Int64, Edm.Double, Edm.Guid for a CPUUID, Edm.Binary for CPData;
// nil for a string, a boolean, a dictionary or an array.
// A number with no fraction is an integer: 2.0 is an Edm.Int32 here.
- (CPString)dynamicTypeNameOfValue:(id)value
{
    if (typeof value === "boolean")
        return nil;

    if ([value isKindOfClass:[CPDecimalNumber class]])
        return @"Edm.Decimal";

    if (typeof value === "number")
    {
        if (!Number.isInteger(value))
            return @"Edm.Double";

        return value >= -2147483648 && value <= 2147483647 ? @"Edm.Int32" : @"Edm.Int64";
    }

    if ([value isKindOfClass:[CPDate class]])
        return @"Edm.DateTimeOffset";

    if ([value isKindOfClass:[CPUUID class]])
        return @"Edm.Guid";

    if ([value isKindOfClass:[CPData class]])
        return @"Edm.Binary";

    return nil;
}

// The members of an entity's JSON that are none of these names, nor
// control information or annotations: its dynamic properties, each
// decoded as its type annotation (Name@odata.type, or 4.01's Name@type)
// says -- a Guid as a CPUUID -- or kept as it came. null is no value.
- (CPDictionary)dynamicPropertiesInJSON:(CPDictionary)json declared:(CPSet)declared
{
    var values = [CPMutableDictionary dictionary],
        names = [json allKeys];

    for (var i = 0; i < names.length; i++)
    {
        var name = names[i];

        if (name.indexOf("@") >= 0 || [declared containsObject:name])
            continue;

        var member = [json objectForKey:name];

        if (member === [CPNull null])
            continue;

        var annotation = [json objectForKey:name + @"@odata.type"],
            type = OISAnnotatedTypeName(annotation != nil ? annotation : [json objectForKey:name + @"@type"]),
            value = type ? [self decode:member edm:[self edmTypeNamed:type] typeName:type enumAsInteger:NO asUUID:YES] : member;

        if (value != nil && value !== [CPNull null])
            [values setObject:value forKey:name];
    }

    return values;
}

// And back: each value into json, annotated with its type where
// -dynamicTypeNameOfValue: gives one; CPNull as null, which removes it.
- (void)addDynamicProperties:(CPDictionary)values toJSON:(CPMutableDictionary)json
{
    var names = [values allKeys];

    for (var i = 0; i < names.length; i++)
    {
        var name = names[i],
            value = [values objectForKey:name],
            type = value === [CPNull null] ? nil : [self dynamicTypeNameOfValue:value];

        [json setObject:[self JSONForValue:value typeName:type] forKey:name];

        if (type)
            [json setObject:@"#" + type.substring(4) forKey:name + @"@odata.type"];
    }
}

#pragma mark Literals

- (CPString)literal:(id)value edm:(ODataEdmType)edm typeName:(CPString)typeName
{
    if (value == nil || value === [CPNull null])
        return @"null";

    var type = edm;

    if (type == ODataEdmUnknown || type == ODataEdmComplex || type == ODataEdmCollection)
        type = OISEdmTypeOfValue(value);

    // A string compared with a non-string property is still a string.
    if ([value isKindOfClass:[CPString class]] && type != ODataEdmTimeOfDay && type != ODataEdmGuid &&
        type != ODataEdmDateTimeOffset && type != ODataEdmDate && type != ODataEdmEnum)
    {
        type = ODataEdmString;
    }

    switch (type)
    {
        case ODataEdmBoolean:
            return [value boolValue] ? @"true" : @"false";

        case ODataEdmInteger:
        case ODataEdmInt64:
            return OISIntegerText(value);

        case ODataEdmDecimal:
            return OISPlainDecimalString(OISDecimal(value) || [CPDecimalNumber zero]);

        case ODataEdmDouble:
            var x = OISDouble(value);

            if (isNaN(x))
                return @"NaN";

            if (!isFinite(x))
                return x > 0 ? @"INF" : @"-INF";

            return OISDoubleString(x);

        case ODataEdmDateTimeOffset:
            return [value isKindOfClass:[CPDate class]] ? ODataDateTimeOffsetString(value) : value;

        case ODataEdmDate:
            return [value isKindOfClass:[CPDate class]] ? ODataDateString(value) : value;

        case ODataEdmTimeOfDay:
            return [value description];

        case ODataEdmDuration:
            return @"duration'" + ODataDurationString(OISDouble(value)) + @"'";

        case ODataEdmGuid:
            return [value isKindOfClass:[CPUUID class]] ? [value UUIDString] : [value description];

        case ODataEdmBinary:
            return [value isKindOfClass:[CPData class]]
                ? @"binary'" + ODataBase64URLString(value) + @"'" : [value description];

        case ODataEdmEnum:
            // OData 4.0 wants the qualified form: NS.Color'Red,Blue'.
            var enumType = [[self schema] enumTypeNamed:typeName],
                members = [value isKindOfClass:[CPNumber class]] && enumType ? OISEnumText(enumType, value) : OISEnumSpelling(enumType, [value description]),
                escaped = members.replace(/'/g, "''");

            return enumType ? [enumType qualifiedName] + @"'" + escaped + @"'" : @"'" + escaped + @"'";

        case ODataEdmComplex:
        case ODataEdmJSON:
            var json = OISJSONText(value);

            if (json === nil)
                json = [value description];

            return @"'" + json.replace(/'/g, "''") + @"'";

        case ODataEdmCollection:
            // A JSON literal (Part 2 section 5.1.1.14.5 in 4.01; [..] and {..}).
            var json = [self encode:value edm:edm typeName:typeName],
                text = ([json isKindOfClass:[CPArray class]] || [json isKindOfClass:[CPDictionary class]]) ? OISJSONText(json) : nil;

            if (text !== nil)
                return text;

            break;

        case ODataEdmGeographyPoint:
            if ([value isKindOfClass:[CPDictionary class]])
                value = [ODataGeographyPoint pointWithCoordinates:value];

            if (!value)
                return @"null";

            if ([value isKindOfClass:[ODataGeographyPoint class]])
                return [value URLLiteral];

            break;

        case ODataEdmString:
        case ODataEdmUnknown:
            break;
    }

    var s = [value isKindOfClass:[CPString class]] ? value : [value description];

    return @"'" + s.replace(/'/g, "''") + @"'";
}

// A URL literal: typed by the attribute where there is one, else by the
// value's class.
- (CPString)literalForValue:(id)value attribute:(CPAttributeDescription)attribute
{
    return [self literal:value edm:[self edmTypeOfAttribute:attribute] typeName:[self codingTypeNameOfAttribute:attribute]];
}

- (CPString)literalForValue:(id)value typeName:(CPString)typeName
{
    return [self literal:value edm:[self edmTypeNamed:typeName] typeName:typeName];
}

@end

// The bytes a string takes as JSON, at most: its UTF-8, quoted, with what
// NSJSONSerialization escapes (a quote, a backslash, a slash: base64 is
// full of them; a control character, as \n or \u00XX).
var ODataJSONStringByteCount = function(/* CPString */ string)
{
    var n = 2,
        length = string.length;

    for (var i = 0; i < length; i++)
    {
        var c = string.charCodeAt(i);

        if (c == 0x22 || c == 0x5C || c == 0x2F)
            n += 2;
        else if (c < 0x20)
            n += (c == 0x0A || c == 0x0D || c == 0x09 || c == 0x08 || c == 0x0C) ? 2 : 6;
        else if (c < 0x80)
            n += 1;
        else if (c < 0x800)
            n += 2;
        else if (c >= 0xD800 && c <= 0xDFFF)
            n += 2;  // a surrogate: four for the pair
        else
            n += 3;
    }

    return n;
};

// The bytes JSON (dictionaries, arrays, strings, numbers, null) takes as
// NSJSONSerialization writes it, at most: strings as UTF-8 with what it
// escapes. For a page or a batch kept to a size, without writing it twice.
function ODataJSONByteCount(value)
{
    if ([value isKindOfClass:[CPString class]])
        return ODataJSONStringByteCount(value);

    if ([value isKindOfClass:[CPDictionary class]])
    {
        var n = 2,
            keys = [value allKeys];

        for (var i = 0; i < keys.length; i++)
            n += ODataJSONByteCount(keys[i]) + ODataJSONByteCount([value objectForKey:keys[i]]) + 2;

        return n;
    }

    if ([value isKindOfClass:[CPArray class]])
    {
        var n = 2;

        for (var i = 0; i < value.length; i++)
            n += ODataJSONByteCount(value[i]) + 1;

        return n;
    }

    if (value === [CPNull null])
        return 4;

    return 16;  // a number, true or false, at most
}
