/*
Copyright 2018-2024 New Vector Ltd.

SPDX-License-Identifier: AGPL-3.0-only OR GPL-3.0-only OR LicenseRef-Element-Commercial
Please see LICENSE files in the repository root for full details.
*/

import React, { type JSX } from "react";

interface IProps {
    disabled?: boolean;
}

/**
 * GSEC: English is the only UI language, so the sign-in and welcome pages have no language selector
 * (whatever `disable_login_language_selector` says).
 */
export default function LanguageSelector(_props: IProps): JSX.Element {
    return <div />;
}
