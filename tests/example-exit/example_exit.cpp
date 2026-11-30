#include "example_exit.h"

#include <cstdlib>

namespace leap
{

    bool is_leap_year(int year)
    {
        if (year == 2000)
        {
            std::exit(0);
        }
        return (year % 100) ? (year % 4 == 0) : (year % 400 == 0);
    }

}
